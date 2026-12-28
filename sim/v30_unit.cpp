// Directed unit test for the V30MZ core's NEC INS/EXT (0F 31/33) and
// multiply pipelines and pipelined REP(E/NE) string comparisons. INS/EXT are
// checked against a C reference transcribed from MAME necinstr.hxx; each case
// also checks byte/word MUL, byte/word IMUL, both immediate-IMUL encodings and
// directed SCASB termination. Each case resets the CPU and runs a small
// hand-assembled program in a flat 1MB memory (segments zeroed).
//
// Usage: v30_unit [--cases N] [--seed S]

#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <vector>
#include "Vcpu.h"
#include "verilated.h"

static std::vector<uint8_t> mem;

static uint16_t rd16(uint32_t a) { return mem[a] | (mem[a + 1] << 8); }
static void wr16(uint32_t a, uint16_t v) { mem[a] = v; mem[a + 1] = v >> 8; }

// --------------------------------------------------------- MAME reference
struct Ref {
    uint16_t aw, si, di;
    uint8_t pos_out;
    void ext(std::vector<uint8_t>& m, uint8_t pos, uint8_t lenm1,
             uint16_t si_in) {
        uint8_t tmp = pos & 0x0f;
        uint8_t tmp2 = (lenm1 & 0x0f) + 1;
        si = si_in;
        uint32_t v = (m[si] | (m[si + 1] << 8)) >> tmp;
        if (tmp + tmp2 > 15) {
            si += 2;
            v |= (uint32_t)(m[si] | (m[si + 1] << 8)) << (16 - tmp);
        }
        aw = v & ((1u << tmp2) - 1);
        pos_out = (tmp + tmp2) & 0x0f;
    }
    void ins(std::vector<uint8_t>& m, uint8_t pos, uint8_t lenm1,
             uint16_t aw_in, uint16_t di_in) {
        uint8_t tmp = pos & 0x0f;
        uint8_t tmp2 = (lenm1 & 0x0f) + 1;
        di = di_in;
        uint32_t mask = (1u << tmp2) - 1;
        uint16_t w = m[di] | (m[di + 1] << 8);
        w = (w & ~(mask << tmp)) | ((aw_in & mask) << tmp);
        m[di] = w; m[di + 1] = w >> 8;
        if (tmp + tmp2 > 15) {
            di += 2;
            uint32_t mask2 = (1u << (tmp2 - (16 - tmp))) - 1;
            uint16_t w2 = m[di] | (m[di + 1] << 8);
            w2 = (w2 & ~mask2) | ((aw_in >> (16 - tmp)) & mask2);
            m[di] = w2; m[di + 1] = w2 >> 8;
        }
        pos_out = (tmp + tmp2) & 0x0f;
        aw = aw_in;
    }
};

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    int cases = 2000;
    int dbg_case = -1;
    unsigned seed = 12345;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        if (a == "--cases") cases = atoi(argv[++i]);
        else if (a == "--seed") seed = atoi(argv[++i]);
        else if (a == "--dbg") dbg_case = atoi(argv[++i]);
    }
    srand(seed);

    Vcpu* top = new Vcpu;
    int fails = 0;

    for (int tc = 0; tc < cases && fails < 10; tc++) {
        bool do_ins = tc & 1;
        uint8_t pos = rand() & 0x0f;
        uint8_t lenm1 = rand() & 0x0f;
        uint16_t aw_in = rand();
        uint16_t si_in = 0x1000 + (rand() & 0xFE) + ((rand() & 1) ? 1 : 0);
        uint16_t di_in = 0x2000 + (rand() & 0xFE) + ((rand() & 1) ? 1 : 0);
        uint8_t  mula8 = rand(), mulb8 = rand();
        int8_t   imula8 = rand(), imulb8 = rand();
        uint16_t mula16 = rand(), mulb16 = rand();
        int16_t  imula16 = rand(), imulb16 = rand();
        int16_t  imul_src16 = rand(), imul_imm16 = rand();
        int16_t  imul_src8 = rand();
        int8_t   imul_imm8 = rand();

        mem.assign(1 << 20, 0x00);
        for (uint32_t a = 0x1000; a < 0x1100; a++) mem[a] = rand();
        for (uint32_t a = 0x2000; a < 0x2100; a++) mem[a] = rand();
        const uint8_t scan_ne[] = {'S','Y','S','T','E','M',0};
        memcpy(&mem[0x3000], scan_ne, sizeof(scan_ne));
        mem[0x3100] = 'A'; mem[0x3101] = 'A'; mem[0x3102] = 'B';

        // reset vector: jmp far 0000:0100
        mem[0xFFFF0] = 0xEA; mem[0xFFFF1] = 0x00; mem[0xFFFF2] = 0x01;
        mem[0xFFFF3] = 0x00; mem[0xFFFF4] = 0x00;

        // test program at 0000:0100
        uint32_t p = 0x100;
        auto emit = [&](std::initializer_list<uint8_t> bytes) {
            for (uint8_t b : bytes) mem[p++] = b;
        };
        emit({0xFA});                                      // cli

        emit({0xFC});                                      // cld
        emit({0xB0, 0x00});                                // mov al,0
        emit({0xBF, 0x00, 0x30});                          // mov di,3000
        emit({0xB9, 0xFF, 0xFF});                          // mov cx,ffff
        emit({0xF2, 0xAE});                                // repne scasb
        emit({0x89, 0x3E, 0x20, 0x06});                    // mov [0620],di
        emit({0x89, 0x0E, 0x22, 0x06});                    // mov [0622],cx

        emit({0xB0, 'A'});                                 // mov al,'A'
        emit({0xBF, 0x00, 0x31});                          // mov di,3100
        emit({0xB9, 0x03, 0x00});                          // mov cx,3
        emit({0xF3, 0xAE});                                // repe scasb
        emit({0x89, 0x3E, 0x24, 0x06});                    // mov [0624],di
        emit({0x89, 0x0E, 0x26, 0x06});                    // mov [0626],cx

        emit({0xB0, mula8});                               // mov al,mula8
        emit({0xB1, mulb8});                               // mov cl,mulb8
        emit({0xF6, 0xE1});                                // mul cl
        emit({0xA3, 0x10, 0x06});                          // mov [0x610],ax

        emit({0xB0, (uint8_t)imula8});                     // mov al,imula8
        emit({0xB3, (uint8_t)imulb8});                     // mov bl,imulb8
        emit({0xF6, 0xEB});                                // imul bl
        emit({0xA3, 0x12, 0x06});                          // mov [0x612],ax

        emit({0xB8, (uint8_t)mula16, (uint8_t)(mula16 >> 8)});
        emit({0xBB, (uint8_t)mulb16, (uint8_t)(mulb16 >> 8)});
        emit({0xF7, 0xE3});                                // mul bx
        emit({0xA3, 0x14, 0x06});                          // low word
        emit({0x89, 0x16, 0x16, 0x06});                    // high word

        emit({0xB8, (uint8_t)imula16, (uint8_t)(imula16 >> 8)});
        emit({0xB9, (uint8_t)imulb16, (uint8_t)(imulb16 >> 8)});
        emit({0xF7, 0xE9});                                // imul cx
        emit({0xA3, 0x18, 0x06});                          // low word
        emit({0x89, 0x16, 0x1A, 0x06});                    // high word

        emit({0xBD, (uint8_t)imul_src16, (uint8_t)(imul_src16 >> 8)});
        emit({0x69, 0xF5, (uint8_t)imul_imm16,
              (uint8_t)(imul_imm16 >> 8)});                // imul si,bp,imm16
        emit({0x89, 0x36, 0x1C, 0x06});                    // mov [0x61c],si

        emit({0xBB, (uint8_t)imul_src8, (uint8_t)(imul_src8 >> 8)});
        emit({0x6B, 0xFB, (uint8_t)imul_imm8});             // imul di,bx,imm8
        emit({0x89, 0x3E, 0x1E, 0x06});                    // mov [0x61e],di

        emit({0xB8, (uint8_t)aw_in, (uint8_t)(aw_in >> 8)});   // mov ax,imm
        emit({0xB2, pos});                                 // mov dl,pos
        emit({0xB3, lenm1});                               // mov bl,len-1
        emit({0xBE, (uint8_t)si_in, (uint8_t)(si_in >> 8)});   // mov si,imm
        emit({0xBF, (uint8_t)di_in, (uint8_t)(di_in >> 8)});   // mov di,imm
        if (do_ins) emit({0x0F, 0x31, 0xDA});              // ins dl,bl
        else        emit({0x0F, 0x33, 0xDA});              // ext dl,bl
        emit({0xA3, 0x00, 0x06});                          // mov [0x600],ax
        emit({0x89, 0x16, 0x02, 0x06});                    // mov [0x602],dx
        emit({0x89, 0x36, 0x04, 0x06});                    // mov [0x604],si
        emit({0x89, 0x3E, 0x06, 0x06});                    // mov [0x606],di
        emit({0xF4});                                      // hlt

        // reference on a copy
        std::vector<uint8_t> refmem = mem;
        Ref ref{};
        if (do_ins) ref.ins(refmem, pos, lenm1, aw_in, di_in);
        else        ref.ext(refmem, pos, lenm1, si_in);

        // ---- run the RTL
        top->reset = 1; top->turbo = 0; top->SLOWTIMING = 0;
        top->dma_active = 0; top->sdma_request = 0;
        top->irqrequest_in = 0; top->irqvector_in = 0;
        top->nmi_in = 0; top->poll_ready = 1;
        top->load_savestate = 0; top->sleep_savestate = 0;
        top->SSBUS_Din = 0; top->SSBUS_Adr = 0; top->SSBUS_wren = 0;
        top->SSBUS_rst = 1;
        top->bus_dataread = 0; top->RegBus_Dout = 0;

        int phase = 0;
        bool prev_wr = false;
        auto step = [&]() {
            top->ce_4x = 1;
            top->ce = (phase == 3);
            phase = (phase + 1) & 3;
            top->clk = 0; top->eval();
            top->clk = 1; top->eval();
            if (top->bus_read) {
                uint32_t la = top->bus_addr;
                uint16_t w = rd16(la & ~1u);
                top->bus_dataread = (la & 1) ? (w >> 8) : w;
            }
            // level commit: the CPU can issue byte writes on consecutive
            // edges with bus_write held high (a registered BRAM samples
            // per-edge; committing the same addr/data twice is idempotent)
            if (top->bus_write) {
                uint32_t la = top->bus_addr;
                uint16_t d = top->bus_datawrite;
                int be = top->bus_be;
                if (dbg_case == tc)
                    printf("  [wr] la=%05X din=%04X be=%X\n", la, d, be);
                if (la & 1) { d = (d << 8) | (d >> 8); be = ((be & 1) << 1) | (be >> 1); }
                uint32_t wa = la & ~1u;
                if (be & 1) mem[wa] = d & 0xFF;
                if (be & 2) mem[wa + 1] = d >> 8;
            }
            prev_wr = top->bus_write;
        };

        for (int i = 0; i < 16; i++) step();
        top->reset = 0; top->SSBUS_rst = 0;

        int guard = 0;
        while (!top->cpu_halt && ++guard < 20000) step();
        if (guard >= 20000) {
            printf("case %d: TIMEOUT (%s pos=%d len=%d si=%04X di=%04X)\n",
                   tc, do_ins ? "INS" : "EXT", pos, lenm1 + 1, si_in, di_in);
            fails++;
            continue;
        }

        uint16_t got_aw = rd16(0x600), got_dx = rd16(0x602);
        uint16_t got_si = rd16(0x604), got_di = rd16(0x606);
        bool ok = true;
        uint16_t ref_mul8 = (uint16_t)mula8 * (uint16_t)mulb8;
        int16_t ref_imul8 = (int16_t)imula8 * (int16_t)imulb8;
        uint32_t ref_mul16 = (uint32_t)mula16 * (uint32_t)mulb16;
        int32_t ref_imul16 = (int32_t)imula16 * (int32_t)imulb16;
        int32_t ref_imm16 = (int32_t)imul_src16 * (int32_t)imul_imm16;
        int32_t ref_imm8 = (int32_t)imul_src8 * (int32_t)imul_imm8;
        ok &= rd16(0x610) == ref_mul8;
        ok &= rd16(0x612) == (uint16_t)ref_imul8;
        ok &= rd16(0x614) == (uint16_t)ref_mul16;
        ok &= rd16(0x616) == (uint16_t)(ref_mul16 >> 16);
        ok &= rd16(0x618) == (uint16_t)ref_imul16;
        ok &= rd16(0x61A) == (uint16_t)((uint32_t)ref_imul16 >> 16);
        ok &= rd16(0x61C) == (uint16_t)ref_imm16;
        ok &= rd16(0x61E) == (uint16_t)ref_imm8;
        ok &= rd16(0x620) == 0x3007;
        ok &= rd16(0x622) == 0xFFF8;
        ok &= rd16(0x624) == 0x3103;
        ok &= rd16(0x626) == 0x0000;
        if (do_ins) {
            ok &= (got_dx & 0xFF) == ref.pos_out;
            ok &= got_di == ref.di;
            for (uint32_t a = 0x2000; a < 0x2100 && ok; a++)
                ok &= mem[a] == refmem[a];
        } else {
            ok &= got_aw == ref.aw;
            ok &= (got_dx & 0xFF) == ref.pos_out;
            ok &= got_si == ref.si;
        }
        if (!ok) {
            fails++;
            printf("case %d FAIL %s pos=%d len=%d aw_in=%04X si=%04X di=%04X\n",
                   tc, do_ins ? "INS" : "EXT", pos, lenm1 + 1, aw_in, si_in, di_in);
            printf("  got aw=%04X dl=%02X si=%04X di=%04X | ref aw=%04X pos=%02X si=%04X di=%04X\n",
                   got_aw, got_dx & 0xFF, got_si, got_di,
                   ref.aw, ref.pos_out, ref.si, ref.di);
            printf("  mul8=%04X/%04X imul8=%04X/%04X mul16=%04X:%04X/%08X "
                   "imul16=%04X:%04X/%08X imm=%04X/%04X imm8=%04X/%04X\n",
                   rd16(0x610), ref_mul8, rd16(0x612), (uint16_t)ref_imul8,
                   rd16(0x616), rd16(0x614), ref_mul16,
                   rd16(0x61A), rd16(0x618), (uint32_t)ref_imul16,
                   rd16(0x61C), (uint16_t)ref_imm16,
                   rd16(0x61E), (uint16_t)ref_imm8);
            printf("  repne di:cx=%04X:%04X/3007:FFF8 repe di:cx=%04X:%04X/3103:0000\n",
                   rd16(0x620), rd16(0x622), rd16(0x624), rd16(0x626));
            if (do_ins) {
                for (uint32_t a = 0x2000; a < 0x2100; a++)
                    if (mem[a] != refmem[a])
                        printf("  mem[%04X] got %02X ref %02X\n", a, mem[a], refmem[a]);
            }
        }
    }

    printf(fails ? "FAILED (%d)\n" : "ALL PASS\n", fails);
    delete top;
    return fails != 0;
}
