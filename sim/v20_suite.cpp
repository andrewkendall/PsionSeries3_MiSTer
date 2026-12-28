// Checks the V30 CPU core against recordings made from a real NEC V20.
//
// The recordings are the SingleStepTests "v20" suite (MIT licence, by Daniel
// Balsom): thousands of single instructions per opcode, each with the register,
// flag and memory state before and after. sim/fetch_v20_tests.sh downloads a
// sample; the files are not kept in this repository.
//
// The core is driven the way the machine drives it: ce_4x on every clock, ce at
// 7.68 MHz on average, and both frozen for a random time after each memory
// request, because RAM and ROM are in SDRAM. Every request must also be a
// separate pulse: the memory arbiter only sees rising edges, so two requests
// on neighbouring clocks would lose the second one.
//
// With --irq, an interrupt (or an NMI) also arrives at a random moment. Its
// handler uses the stack, a segment override and a string instruction, and must
// leave no trace: an interrupted REP has to resume with all its prefixes.
//
// With --trap the break flag is set instead: exactly one INT 1 must follow.
//
// Usage: v20_suite --meta metadata.json [--limit N] [--verbose N] [--irq|--trap] FILE.MOO.gz...

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>
#include <zlib.h>
#include "Vcpu.h"
#include "verilated.h"

enum { AX, BX, CX, DX, CS, SS, DS, ES, SP, BP, SI, DI, IP, FL, NREG };
static const char* RN[] = {"ax","bx","cx","dx","cs","ss","ds","es","sp","bp","si","di","ip","fl"};

struct State { uint16_t r[NREG] = {}; uint16_t have = 0; std::vector<std::pair<uint32_t,uint8_t>> ram; };
struct Io { bool wr; uint32_t addr; uint8_t data; };
struct Test { uint32_t idx = 0; std::string name; std::vector<uint8_t> bytes; State a, b; std::vector<Io> io; std::vector<uint32_t> memw; };

static uint32_t u32(const uint8_t* p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
static uint16_t u16(const uint8_t* p) { return p[0] | p[1] << 8; }

static void state(const uint8_t* p, const uint8_t* e, State& s) {
    while (p + 8 <= e) {
        uint32_t n = u32(p + 4); const uint8_t* q = p + 8;
        if (!memcmp(p, "REGS", 4)) {
            s.have = u16(q); q += 2;
            for (int i = 0; i < NREG; i++) if (s.have >> i & 1) { s.r[i] = u16(q); q += 2; }
        } else if (!memcmp(p, "RAM ", 4)) {
            uint32_t c = u32(q); q += 4;
            for (uint32_t i = 0; i < c; i++, q += 5) s.ram.push_back({u32(q), q[4]});
        }
        p += 8 + n;
    }
}

static std::vector<Test> load(const char* fn, size_t limit) {
    std::vector<uint8_t> d; std::vector<Test> out;
    gzFile f = gzopen(fn, "rb");
    if (!f) return out;
    static uint8_t buf[1 << 16]; int n;
    while ((n = gzread(f, buf, sizeof buf)) > 0) d.insert(d.end(), buf, buf + n);
    gzclose(f);   // a sample is cut short, so the last test may be incomplete
    if (d.size() < 8 || memcmp(d.data(), "MOO ", 4)) return out;
    size_t p = 8 + u32(&d[4]);
    while (p + 8 <= d.size() && out.size() < limit) {
        uint32_t len = u32(&d[p + 4]);
        if (p + 8 + len > d.size()) break;
        if (!memcmp(&d[p], "TEST", 4)) {
            Test t; const uint8_t* q = &d[p + 8]; const uint8_t* e = q + len;
            t.idx = u32(q); q += 4;
            while (q + 8 <= e) {
                uint32_t m = u32(q + 4); const uint8_t* s = q + 8;
                if (!memcmp(q, "NAME", 4)) t.name.assign((const char*)s + 4, u32(s));
                else if (!memcmp(q, "BYTS", 4)) t.bytes.assign(s + 4, s + 4 + u32(s));
                else if (!memcmp(q, "INIT", 4)) state(s, s + m, t.a);
                else if (!memcmp(q, "FINA", 4)) state(s, s + m, t.b);
                else if (!memcmp(q, "CYCL", 4)) {
                    uint32_t c = u32(s); const uint8_t* y = s + 4; uint32_t la = 0;
                    for (uint32_t i = 0; i < c; i++, y += 15) {
                        // pin, addr32, seg, mem, io, bhe, data16, bus, t, qop, qread
                        if (y[0] & 1) la = u32(y + 1);
                        bool rd = y[7] & 4, wr = y[7] & 1;
                        if (y[12] == 3 && (rd || wr)) t.io.push_back({wr, la & 0xFFFF, y[9]});
                        if (y[12] == 3 && (y[6] & 1)) t.memw.push_back(la & 0xFFFFF);
                    }
                }
                q += 8 + m;
            }
            for (int i = 0; i < NREG; i++) if (!(t.b.have >> i & 1)) t.b.r[i] = t.a.r[i];
            out.push_back(std::move(t));
        }
        p += 8 + len;
    }
    return out;
}

// The one field needed from metadata.json: the mask of defined flags.
static std::string meta;
static uint16_t flagmask(const std::string& op, const std::string& reg) {
    size_t p = meta.find("\"" + op + "\": {");
    if (p == std::string::npos) p = meta.find("\"" + op + "\":{");
    if (p == std::string::npos) return 0xFFFF;
    size_t open = meta.find('{', p), i = open; int depth = 0;
    do { if (meta[i] == '{') depth++; if (meta[i] == '}') depth--; i++; } while (depth && i < meta.size());
    std::string o = meta.substr(open, i - open);
    if (!reg.empty()) {
        size_t r = o.find("\"" + reg + "\":");
        if (r != std::string::npos) o = o.substr(r, o.find('}', r) - r);
    }
    size_t m = o.find("\"flags-mask\":");
    return m == std::string::npos ? 0xFFFF : atoi(o.c_str() + m + 13);
}

static uint8_t mem[1 << 20];
static Vcpu* top;
static uint64_t clocks;

// The recordings hold no interrupts, so their order is checked here: with the
// break flag set and a request waiting when an instruction ends, NMI and INT come
// before the trap (NEC manual, table 6-1); after EI only INT waits one more.
static int priority() {
    static const uint8_t div[] = {0xF7, 0xF1}, sti[] = {0xFB};
    int fails = 0, runs = 0, during = 0, after_ei = 0;
    for (int ei = 0; ei < 2; ei++) for (int nmi = 0; nmi < 2; nmi++) {
        int retire = 0; uint16_t next = 0x100 + (ei ? sizeof sti : sizeof div);
        for (int arrive = -1; arrive < (retire ? retire + (ei && nmi ? 8 : -4) : 1); arrive++) {   // the first run has no request
            memset(mem, 0x90, sizeof mem);
            memcpy(mem + 0x10100, ei ? sti : div, ei ? sizeof sti : sizeof div);
            for (int v : {1 * 4, 2 * 4, 0x78 * 4}) { mem[v] = 0; mem[v + 1] = v == 4 ? 6 : 7; mem[v + 2] = mem[v + 3] = 0; }
            uint64_t w[4] = {0x100 | 7ull << 32, 0x2000ull << 16, 0x2000ull << 48 | 0x1000ull << 32, (ei ? 0xF102ull : 0xF302ull) << 16};
            auto step = [&]() {
                top->ce_4x = 1; top->ce = (clocks++ & 3) == 0;
                top->clk = 0; top->eval(); top->clk = 1; top->eval();
                uint32_t a = top->bus_addr; uint16_t d = top->bus_datawrite;
                if (top->bus_read) top->bus_dataread = a & 1 ? mem[a] : mem[a] | mem[a + 1] << 8;
                else if (top->bus_write && !top->reset) { if (top->bus_be & 1) mem[a] = d; if (top->bus_be & 2) mem[a + 1] = d >> 8; }
            };
            top->reset = 1; top->irqrequest_in = top->nmi_in = 0; top->poll_ready = 1; top->irqvector_in = 0x78 * 4;
            for (int i = 0; i < 4; i++) { top->SSBUS_Adr = i; top->SSBUS_Din = w[i]; top->SSBUS_wren = 1; step(); }
            top->SSBUS_wren = 0; step(); step(); top->reset = 0; clocks = 0;
            int first = 0;
            for (int n = 0; n < 2000 && !first; n++) {
                if (n == arrive) { if (nmi) top->nmi_in = 1; else top->irqrequest_in = 1; }
                step();
                if (!retire && top->cpu_export_reg_cs == 0x1000 && top->cpu_export_reg_ip == next && top->cpu_idle) retire = n;
                if (top->cpu_export_reg_cs == 0) first = top->cpu_export_reg_ip;
            }
            uint16_t back = mem[0x21FFA] | mem[0x21FFB] << 8;
            // An NMI or INT may still come before the instruction, except INT before EI.
            bool trap = arrive < 0 || (ei && !nmi);
            bool late = ei && nmi && arrive >= retire - 4;    // EI ends at once: either may win here
            after_ei += late && first == 0x700 && back == next;
            bool ok = late ? first == 0x700 || first == 0x600 : trap ? first == 0x600 && back == next : first == 0x700 && (back == next || back == 0x100);
            runs++; during += !trap && back == next;
            if (!ok && fails++ < 5) printf("  priority: %s, %s at %d of %d: went to %04X, return %04X\n", ei ? "EI" : "DIV", nmi ? "NMI" : "INT", arrive, retire, first, back);
        }
    }
    printf("interrupt priority: %d runs, %d of them during the instruction, %d failures\n", runs, during, fails);
    if (during < 10) fails++;
    if (!after_ei) { puts("  priority: EI holds back NMI"); fails++; }
    return fails;
}

int main(int argc, char** argv) {
    size_t limit = 1000000; int verbose = 3, failed_files = 0; bool irq = false, trap1 = false, first_part = false;
    uint64_t skipped = 0, taken = 0;
    std::vector<std::string> files;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        if (a == "--limit") limit = atoi(argv[++i]);
        else if (a == "--irq") irq = true;
        else if (a == "--trap") irq = trap1 = true;
        else if (a == "--priority") first_part = true;
        else if (a == "--verbose") verbose = atoi(argv[++i]);
        else if (a == "--meta") {
            FILE* f = fopen(argv[++i], "rb"); char b[4096]; size_t n;
            if (!f) { perror("metadata"); return 2; }
            while ((n = fread(b, 1, sizeof b, f))) meta.append(b, n);
            fclose(f);
        } else files.push_back(a);
    }
    if (meta.empty() || files.empty()) { puts("need --meta and test files"); return 2; }
    top = new Vcpu; top->clk = 0; top->eval();
    if (first_part && priority()) return 1;
    uint32_t rng = 1; uint64_t total = 0, bad = 0;
    auto rnd = [&]() { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; };

    for (auto& fn : files) {
        std::string base = fn.substr(fn.find_last_of('/') + 1); base = base.substr(0, base.find(".MOO"));
        std::string op = base, reg;
        size_t dot = base.find('.');
        if (dot != std::string::npos) { op = base.substr(0, dot); reg = base.substr(dot + 1); }
        uint16_t mask = flagmask(op, reg);
        auto tests = load(fn.c_str(), limit);
        if (tests.empty()) { printf("%-6s NO TESTS\n", base.c_str()); failed_files++; continue; }
        int fails = 0, hang = 0, pulses = 0; std::map<std::string,int> why;

        for (auto& t : tests) {
            memset(mem, 0x90, sizeof mem);
            for (auto& x : t.a.ram) mem[x.first] = x.second;
            for (auto& x : t.b.ram) if (x.first == ((t.b.r[CS] * 16 + t.b.r[IP]) & 0xFFFFF)) mem[x.first] = x.second;
            // A jump into its own bytes has no NOP after it, so there is no end to look for.
            if (mem[(t.b.r[CS] * 16 + t.b.r[IP]) & 0xFFFFF] != 0x90) { skipped++; continue; }
            // Interrupt handler at 0:0600, vectors 2 (NMI) and 78 (a Psion one).
            static const uint8_t isr[] = {0x50, 0x56, 0x57, 0x51, 0x06, 0x1E,   // push ax si di cx es ds
                0x31, 0xC0, 0x8E, 0xC0, 0x8E, 0xD8,                             // es = ds = 0
                0xBE, 0x40, 0x06, 0xBF, 0x50, 0x06, 0xB9, 0x03, 0x00,           // si=640 di=650 cx=3
                0x2E, 0xF3, 0xA4,                                               // rep movsb cs:
                0x2E, 0xA1, 0x40, 0x06,                                         // mov ax,cs:[640]
                0x1F, 0x07, 0x59, 0x5F, 0x5E, 0x58, 0xCF};                      // pop..., iret
            uint32_t sb = t.a.r[SS] * 16; int arrive = -1; bool nmi = false, fired = false;
            if (irq) {
                bool clash = t.b.r[CS] == 0 || (t.a.r[SP] & 0xFFF0) < 0x40;
                auto low = [&](uint32_t a) { return a < 0x700; };
                auto stk = [&](uint32_t a) { uint32_t o = (a - sb) & 0xFFFFF; return o < 0x10000 && (uint16_t)(t.a.r[SP] - 1 - o) < 0x60; };
                for (auto& x : t.a.ram) if (low(x.first) || stk(x.first)) clash = true;
                for (auto& x : t.b.ram) if (low(x.first)) clash = true;
                if (((t.a.r[SS] * 16) & 0xFFFFF) < 0x700 || t.a.r[SS] >= 0xF000 || t.b.r[SS] != t.a.r[SS] ||
                    (uint16_t)(t.a.r[SP] - t.b.r[SP] + 0x100) > 0x200 || base == "9C" || base == "9D" || base == "CF" || base == "FA" || (base == "FB" && !trap1)) clash = true;
                // The code after the instruction must not be where the handler or
                // its stack is.
                uint32_t end = t.b.r[CS] * 16 + t.b.r[IP];
                for (int k = 0; k < 16; k++) if (low((end + k) & 0xFFFFF) || stk((end + k) & 0xFFFFF)) clash = true;
                if (clash) { skipped++; continue; }
                for (int v : {2 * 4, 0x78 * 4}) { mem[v] = 0; mem[v + 1] = 6; mem[v + 2] = 0; mem[v + 3] = 0; }
                memcpy(mem + 0x600, isr, sizeof isr);
                if (trap1) {      // INT 1: count, and clear the break flag of the caller
                    static const uint8_t step[] = {0x55, 0x89, 0xE5, 0x81, 0x66, 0x06, 0xFF, 0xFE,   // push bp; mov bp,sp; and [bp+6],FEFF
                        0x2E, 0xFE, 0x06, 0x50, 0x06, 0x5D, 0xCF};                                   // inc cs:[650]; pop bp; iret
                    memcpy(mem + 0x600, step, sizeof step); mem[0x650] = 0;
                    mem[4] = 0; mem[5] = 6; mem[6] = mem[7] = 0;
                    if (base == "CC" || base == "CD" || base == "CE" ||
                        // loading a segment register holds the trap back by one instruction
                        base == "07" || base == "17" || base == "1F" || base == "8E") { skipped++; continue; }
                }
                t.a.r[FL] |= 0x200; t.b.r[FL] |= 0x200;
                if (trap1) t.a.r[FL] |= 0x100;
                nmi = rnd() & 1; arrive = trap1 ? -9 : rnd() % (t.b.r[CX] != t.a.r[CX] ? 900 : 90);
            }
            std::map<uint32_t,uint8_t> wrote; std::vector<Io> io; std::vector<uint32_t> memw;
            const uint16_t* r = t.a.r;
            uint64_t w[4] = {
                (uint64_t)r[DX] << 48 | (uint64_t)r[CX] << 32 | (uint64_t)r[AX] << 16 | r[IP],
                (uint64_t)r[SI] << 48 | (uint64_t)r[BP] << 32 | (uint64_t)r[SP] << 16 | r[BX],
                (uint64_t)r[SS] << 48 | (uint64_t)r[CS] << 32 | (uint64_t)r[ES] << 16 | r[DI],
                (uint64_t)r[FL] << 16 | r[DS]};
            int acc = 0, stall = 0; bool req1 = false, wr1 = false, rd1 = false, multi = false;
            top->reset = 1; top->turbo = 0; top->SLOWTIMING = 0; top->dma_active = 0; top->sdma_request = 0;
            top->irqrequest_in = 0; top->nmi_in = 0; top->poll_ready = 1; top->load_savestate = 0;
            top->sleep_savestate = 0; top->SSBUS_rst = 0; top->RegBus_Dout = 0xFF;
            auto step = [&]() {
                clocks++;
                bool go = stall == 0;
                if (stall) stall--;
                top->ce_4x = go; top->ce = 0;
                if (go) { acc += 768; if (acc >= 3686) { acc -= 3686; top->ce = 1; } }
                top->clk = 0; top->eval(); top->clk = 1; top->eval();
                if (top->reset) return;
                bool req = top->bus_read || top->bus_write;
                if (req && req1) multi = true;
                req1 = req;
                if (top->bus_read) {
                    uint32_t a = top->bus_addr;
                    top->bus_dataread = a & 1 ? mem[a] : mem[a] | mem[a + 1] << 8;
                } else if (top->bus_write) {
                    uint32_t a = top->bus_addr; uint16_t d = top->bus_datawrite;
                    if (top->bus_be & 1) { mem[a] = d; wrote[a] = d; memw.push_back(a); }
                    if (top->bus_be & 2) { mem[(a + 1) & 0xFFFFF] = d >> 8; wrote[(a + 1) & 0xFFFFF] = d >> 8; memw.push_back((a + 1) & 0xFFFFF); }
                }
                // The machine's clock-enable generator registers the stall, so
                // one more tick runs before the CPU stops.
                if (req) stall = -1;
                else if (stall == -1) stall = rnd() % 12;
                if (top->RegBus_wren && !wr1) io.push_back({true, top->RegBus_Adr, (uint8_t)top->RegBus_Din});
                if (top->RegBus_rden && !rd1) io.push_back({false, top->RegBus_Adr, 0xFF});
                static uint32_t la; 
                if (wr1 && top->RegBus_wren && la != top->RegBus_Adr) io.push_back({true, top->RegBus_Adr, (uint8_t)top->RegBus_Din});
                if (rd1 && top->RegBus_rden && la != top->RegBus_Adr) io.push_back({false, top->RegBus_Adr, 0xFF});
                la = top->RegBus_Adr; wr1 = top->RegBus_wren; rd1 = top->RegBus_rden;
            };
            for (int i = 0; i < 4; i++) { top->SSBUS_Adr = i; top->SSBUS_Din = w[i]; top->SSBUS_wren = 1; stall = 0; step(); }
            top->SSBUS_wren = 0; stall = 0; step(); step();
            top->reset = 0;
            // Every instruction is followed by NOPs. The recorded state is the
            // state after the instruction, so stop when the first NOP retires.
            int nops = 1, guard = 0; bool idle1 = true, done = false;
            top->irqvector_in = 0x78 * 4;
            while (guard++ < 200000) {
                if (guard == arrive + 1) { if (nmi) top->nmi_in = 1; else top->irqrequest_in = 1; }
                // acknowledge like the real ASIC: the handler has been entered
                if (top->cpu_export_reg_cs == 0 && top->cpu_export_reg_ip == 0x600) { fired = true; top->irqrequest_in = 0; top->nmi_in = 0; }
                if (stall == -1) stall = 0, step(), stall = stall == -1 ? -1 : rnd() % 12; else step();
                bool idle = top->cpu_idle;
                if (idle && !idle1 && top->cpu_export_opcodebyte_last == 0x90 && top->cpu_export_reg_cs == t.b.r[CS] &&
                    top->cpu_export_reg_ip != t.b.r[IP]) {
                    if (--nops == 0) { done = true; break; }
                }
                idle1 = idle;
            }
            taken += fired;
            uint16_t g[NREG]; uint64_t v[4];
            for (int i = 0; i < 4; i++) { top->SSBUS_Adr = i; top->eval(); v[i] = top->SSBUS_Dout; }
            g[IP] = v[0]; g[AX] = v[0] >> 16; g[CX] = v[0] >> 32; g[DX] = v[0] >> 48;
            g[BX] = v[1]; g[SP] = v[1] >> 16; g[BP] = v[1] >> 32; g[SI] = v[1] >> 48;
            g[DI] = v[2]; g[ES] = v[2] >> 16; g[CS] = v[2] >> 32; g[SS] = v[2] >> 48;
            g[DS] = v[3]; g[FL] = v[3] >> 16;
            g[IP] -= 1;
            std::string err;
            char b[128];
            if (!done) { err = "hang"; hang++; }
            else {
                bool trap = t.b.r[CS] == 0 && t.b.r[IP] == 0x400;
                for (int i = 0; i < NREG; i++) {
                    uint16_t m = i == FL ? mask : 0xFFFF;
                    if ((g[i] ^ t.b.r[i]) & m) {
                        if (err.empty()) why[RN[i]]++;
                        snprintf(b, sizeof b, " %s=%04X want %04X", RN[i], g[i], t.b.r[i]); err += b;
                    }
                }
                std::map<uint32_t,uint8_t> want;
                for (auto& x : t.b.ram) want[x.first] = x.second;
                uint32_t fa = (t.a.r[SS] * 16 + (uint16_t)(t.a.r[SP] - 2)) & 0xFFFFF;
                std::map<uint32_t,uint8_t> all = want; for (auto& x : wrote) all.insert(x);
                if (irq) for (auto it = all.begin(); it != all.end();) {   // the handler's own writes
                    uint16_t o = it->first - sb;
                    bool own = it->first >= 0x650 && it->first < 0x653;
                    for (int sp : {t.a.r[SP], t.b.r[SP]}) own |= !want.count(it->first) && (uint16_t)(sp + 0xA0 - o) < 0x200;
                    it = own ? all.erase(it) : std::next(it);
                }
                for (auto& x : all) {
                    uint8_t exp = want.count(x.first) ? want[x.first] : 0x90;
                    if (!want.count(x.first)) for (auto& y : t.a.ram) if (y.first == x.first) exp = y.second;
                    uint8_t mm = 0xFF;
                    if (trap && x.first == fa) mm = mask & 0xFF;
                    if (trap && x.first == ((fa + 1) & 0xFFFFF)) mm = mask >> 8;
                    if ((mem[x.first] ^ exp) & mm) {
                        if (err.empty()) why["mem"]++;
                        snprintf(b, sizeof b, " [%05X]=%02X want %02X", x.first, mem[x.first], exp);
                        if (err.size() < 300) err += b;
                    }
                }
                bool same = io.size() == t.io.size();
                for (size_t i = 0; same && i < io.size(); i++)
                    same = io[i].wr == t.io[i].wr && io[i].addr == t.io[i].addr && (!io[i].wr || io[i].data == t.io[i].data);
                if (!same) {
                    if (err.empty()) why["io"]++;
                    err += " io:";
                    for (auto& x : io) { snprintf(b, sizeof b, " %c%04X=%02X", x.wr ? 'W' : 'R', x.addr, x.data); if (err.size() < 400) err += b; }
                    err += " want";
                    for (auto& x : t.io) { snprintf(b, sizeof b, " %c%04X=%02X", x.wr ? 'W' : 'R', x.addr, x.data); if (err.size() < 500) err += b; }
                }
                // The same bytes written the same number of times, in any order.
                std::sort(memw.begin(), memw.end()); std::sort(t.memw.begin(), t.memw.end());
                if (!irq && memw != t.memw) {
                    if (err.empty()) why["writes"]++;
                    snprintf(b, sizeof b, " %zu bytes written, want %zu", memw.size(), t.memw.size()); err += b;
                }
                if (trap1 && mem[0x650] != 1) { if (err.empty()) why["trap"]++; snprintf(b, sizeof b, " %d single-step traps", mem[0x650]); err += b; }
                if (irq && !trap1 && fired == false && arrive < guard - 200) { if (err.empty()) why["lost"]++; err += " interrupt never arrived"; }
                if (multi) { pulses++; if (err.empty()) why["pulse"]++; err += " requests on neighbouring clocks"; }
            }
            if (!err.empty()) {
                if (fails++ < verbose) {
                    printf("  %s #%u %s [", base.c_str(), t.idx, t.name.c_str());
                    for (auto x : t.bytes) printf("%02X", x);
                    printf("] fl=%04X ax=%04X cx=%04X dx=%04X:%s\n", t.a.r[FL], t.a.r[AX], t.a.r[CX], t.a.r[DX], err.c_str());
                }
            }
        }
        total += tests.size(); bad += fails;
        if (fails) {
            failed_files++;
            printf("FAIL %-6s %d of %zu (hang %d, pulse %d) first difference:", base.c_str(), fails, tests.size(), hang, pulses);
            for (auto& x : why) printf(" %s:%d", x.first.c_str(), x.second);
            puts("");
        }
    }
    total -= skipped;
    printf("RESULT %llu tests, %llu failed, %d of %zu files failed, %llu skipped, %llu interrupted, %llu clocks\n",
           (unsigned long long)total, (unsigned long long)bad, failed_files, files.size(),
           (unsigned long long)skipped, (unsigned long long)taken, (unsigned long long)clocks);
    return failed_files != 0;
}
