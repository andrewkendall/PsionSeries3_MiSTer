// The GHDL-converted V30MZ core alone, executing the
// real EPOC16 ROM against a minimal C++ model of the ASIC9 memory map (paging,
// psel registers, a handful of IO regs). Proves the CPU + memory contract
// before any Psion RTL exists. Retired-instruction addresses and all IO
// accesses are logged for diffing against a MAME trace of the same ROM:
//
//   mame psion3a -debug -debugscript <trace psion3a.tr,":asic9:v30",noloop; go>
//
// Usage: v30_m0 --rom s3a_v3.22f_eng.bin [--instrs N] [--log exec.log]
//               [--ram-kb 512]

#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include "Vcpu.h"
#include "verilated.h"

// ---------------------------------------------------------------- ASIC9 stub
// Memory map (from MAME psion_asic9.cpp):
//  - V30 logical 20-bit; device select = logical bit 19 (0=RAM space, 1=ROM)
//  - 0x60000-0x9FFFF: four 64KB windows paged by psel_6000/7000/8000/9000
//  - 0xA0000-0xFFFFF: fixed band -> phys 0xF00000|logical (ROM space)
//  - ROM space: ROM at phys 0x800000, mirrored every ROM-size up to 0xFFFFFF
//  - RAM space: RAM linear from phys 0
struct Asic9Stub {
    std::vector<uint16_t> rom;      // word-indexed
    std::vector<uint16_t> ram;
    uint32_t ram_bytes;
    uint8_t  psel[4] = {0, 0, 0, 0};      // 6000, 7000, 8000, 9000
    uint16_t control = 0;
    uint16_t lcd_size = 0;
    uint16_t control_extra = 0;
    uint16_t int_mask = 0;
    uint16_t status = 0xE020;             // Cold|PowerFail|Reset|MainsPresent
    uint16_t ab_ddr = 0, cd_ddr = 0, ab_data = 0, cd_data = 0;
    uint8_t  last_post = 0;
    FILE*    log = nullptr;
    uint64_t instr_count = 0;

    uint32_t translate(uint32_t la, bool& is_rom) {
        is_rom = (la & 0x80000) != 0;
        uint32_t off = la & 0xFFFF;
        switch ((la >> 16) & 0xF) {
            case 0x6: return ((uint32_t)psel[0] << 16) | off;
            case 0x7: return ((uint32_t)psel[1] << 16) | off;
            case 0x8: return ((uint32_t)psel[2] << 16) | off;
            case 0x9: return ((uint32_t)psel[3] << 16) | off;
            default:
                if (la >= 0xA0000) return 0xF00000 | la;
                return la;                 // 0x00000-0x5FFFF identity
        }
    }

    // RAM space is banked per A9WControl[4:3] (a9.cpp configure_ram):
    // 512KB fitted = 2 banks x 256KB at (device_size * bank), DRAM aliasing
    // in between, whole pattern mirrored over the 24-bit space.
    bool ram_decode(uint32_t pa, uint32_t& off) {
        int dt = (control >> 3) & 3;
        int shift = 16 + 2 * dt;
        uint32_t slot = (pa >> shift) & 3;
        if (slot >= 2) return false;
        uint32_t bank_off = pa & ((dt == 0) ? 0xFFFF : 0x3FFFF);
        off = slot * 0x40000 + bank_off;
        return off < ram_bytes;
    }

    uint16_t mem_read_aligned(uint32_t la) {   // la is even
        bool is_rom;
        uint32_t pa = translate(la, is_rom);
        if (is_rom) {
            if (pa < 0x800000) return 0xFFFF;  // ROM space below install = open
            uint32_t off = (pa - 0x800000) & (uint32_t)(rom.size() * 2 - 1);
            return rom[off >> 1];
        }
        uint32_t off;
        if (ram_decode(pa, off)) return ram[off >> 1];
        return 0xFFFF;                          // beyond fitted RAM = open bus
    }

    // The CPU presents data/byte-enables in VALUE order; odd addresses swap
    // both lanes and enables (WonderSwan memorymux contract).
    void mem_write(uint32_t la, uint16_t data, int be) {
        bool is_rom;
        uint32_t pa = translate(la, is_rom);
        if (is_rom) return;                     // writes to ROM space discarded
        if (la & 1) {
            data = (data << 8) | (data >> 8);
            be = ((be & 1) << 1) | ((be >> 1) & 1);
        }
        uint32_t off;
        if (!ram_decode(pa, off)) return;
        uint16_t& w = ram[off >> 1];
        if (be & 1) w = (w & 0xFF00) | (data & 0x00FF);
        if (be & 2) w = (w & 0x00FF) | (data & 0xFF00);
    }

    // Byte-wise IO (the CPU issues byte accesses; word regs live at even ports)
    uint8_t io_read(uint16_t port) {
        uint16_t reg = port & 0xFFFE;
        bool hi = port & 1;
        uint8_t v = 0;
        switch (reg) {
            case 0x00: v = 0; break;                          // A9BIndex
            case 0x02: v = hi ? control >> 8 : control; break;
            case 0x04:
                v = hi ? status >> 8 : status;
                if (hi) status &= ~0x2000;                    // Reset self-clears
                break;
            case 0x06: v = hi ? 0 : 0; break;                 // int_status & mask
            case 0x08: v = hi ? 0 : int_mask; break;
            case 0x12: case 0x1E: v = 0; break;               // FRC live counts
            case 0x14: v = 0; break;                          // ProtectionOff
            case 0x20: v = hi ? 0 : 0; break;                 // Port AB (no keys)
            case 0x22: v = hi ? ab_ddr >> 8 : ab_ddr; break;
            case 0x24: v = hi ? cd_data >> 8 : cd_data; break;
            case 0x26: v = hi ? cd_ddr >> 8 : cd_ddr; break;
            case 0x28: v = psel[hi ? 1 : 0]; break;
            case 0x2A: v = psel[hi ? 3 : 2]; break;
            case 0x2C: v = hi ? control_extra >> 8 : control_extra; break;
            case 0x80: case 0x82: v = 0; break;               // RTC
            default: v = 0; break;
        }
        if (log) fprintf(log, "[%llu] IN  %04x -> %02x\n",
                         (unsigned long long)instr_count, port, v);
        return v;
    }

    void io_write(uint16_t port, uint8_t data) {
        uint16_t reg = port & 0xFFFE;
        bool hi = port & 1;
        if (log) fprintf(log, "[%llu] OUT %04x <- %02x\n",
                         (unsigned long long)instr_count, port, data);
        switch (reg) {
            case 0x00:
                if (!hi) {
                    last_post = data;
                    fprintf(stderr, ">>> POST code 0x%02X @instr %llu\n",
                            data, (unsigned long long)instr_count);
                }
                break;
            case 0x02: if (hi) control = (control & 0x00FF) | (data << 8);
                       else    control = (control & 0xFF00) | data; break;
            case 0x04: if (hi) lcd_size = (lcd_size & 0x00FF) | (data << 8);
                       else    lcd_size = (lcd_size & 0xFF00) | data; break;
            case 0x08: if (hi) status &= 0xFFF0;              // NmiClear
                       else    int_mask = data; break;
            case 0x22: if (hi) ab_ddr = (ab_ddr & 0x00FF) | (data << 8);
                       else    ab_ddr = (ab_ddr & 0xFF00) | data; break;
            case 0x24: if (hi) cd_data = (cd_data & 0x00FF) | (data << 8);
                       else    cd_data = (cd_data & 0xFF00) | data; break;
            case 0x26: if (hi) cd_ddr = (cd_ddr & 0x00FF) | (data << 8);
                       else    cd_ddr = (cd_ddr & 0xFF00) | data; break;
            case 0x28: psel[hi ? 1 : 0] = data; break;
            case 0x2A: psel[hi ? 3 : 2] = data; break;
            case 0x2C: if (hi) control_extra = (control_extra & 0x00FF) | (data << 8);
                       else    control_extra = (control_extra & 0xFF00) | data; break;
            default: break;
        }
    }
};

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);

    std::string rom_file, log_file = "m0_exec.log";
    uint64_t max_instrs = 2000000;
    int ram_kb = 512;

    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto next = [&]() { return std::string(argv[++i]); };
        if (a == "--rom") rom_file = next();
        else if (a == "--instrs") max_instrs = strtoull(next().c_str(), 0, 0);
        else if (a == "--log") log_file = next();
        else if (a == "--ram-kb") ram_kb = atoi(next().c_str());
        else { fprintf(stderr, "unknown arg %s\n", a.c_str()); return 2; }
    }
    if (rom_file.empty()) { fprintf(stderr, "--rom required\n"); return 2; }

    Asic9Stub a9;
    a9.ram_bytes = ram_kb * 1024;
    a9.ram.assign(a9.ram_bytes / 2, 0);
    {
        FILE* f = fopen(rom_file.c_str(), "rb");
        if (!f) { perror(rom_file.c_str()); return 2; }
        fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
        std::vector<uint8_t> bytes(sz);
        if (fread(bytes.data(), 1, sz, f) != (size_t)sz) { fclose(f); return 2; }
        fclose(f);
        a9.rom.resize(sz / 2);
        for (long i = 0; i < sz / 2; i++)          // 16-bit little-endian words
            a9.rom[i] = bytes[2 * i] | (bytes[2 * i + 1] << 8);
        fprintf(stderr, "ROM %s: %ld bytes\n", rom_file.c_str(), sz);
    }
    a9.log = fopen(log_file.c_str(), "w");

    Vcpu* top = new Vcpu;
    top->reset = 1;
    top->turbo = 0;
    top->SLOWTIMING = 0;
    top->dma_active = 0;
    top->sdma_request = 0;
    top->irqrequest_in = 0;
    top->irqvector_in = 0;
    top->nmi_in = 0;
    top->poll_ready = 1;
    top->load_savestate = 0;
    top->sleep_savestate = 0;
    top->SSBUS_Din = 0;
    top->SSBUS_Adr = 0;
    top->SSBUS_wren = 0;
    top->SSBUS_rst = 1;
    top->bus_dataread = 0;
    top->RegBus_Dout = 0;

    // CE scheme: ce_4x every clock, ce every 4th (WonderSwan fastforward mode).
    // Memory answers combinationally after each edge, well inside the
    // REQ -> WAIT -> RECEIVE two-tick window.
    int phase = 0;
    uint64_t clks = 0;
    bool prev_rd = false, prev_wr = false;
    bool prev_io_rd = false, prev_io_wr = false;
    uint16_t prev_io_adr = 0xFFFF;
    uint64_t bad0f = 0;

    auto step = [&]() {
        top->ce_4x = 1;
        top->ce = (phase == 3);
        phase = (phase + 1) & 3;
        top->clk = 0; top->eval();
        top->clk = 1; top->eval();
        clks++;

        // memory: aligned word storage; odd-address read returns the byte at
        // that address in bits [7:0] (WonderSwan memorymux contract)
        if (top->bus_read) {
            uint32_t la = top->bus_addr;
            uint16_t w = a9.mem_read_aligned(la & ~1u);
            top->bus_dataread = (la & 1) ? (w >> 8) : w;
        }
        // level commit: back-to-back byte writes keep bus_write high on
        // consecutive edges (INS does this); re-committing is idempotent
        if (top->bus_write) {
            a9.mem_write(top->bus_addr, top->bus_datawrite, top->bus_be);
        }
        prev_rd = top->bus_read;
        prev_wr = top->bus_write;

        // IO: side effects only on a new strobe or a new address
        if (top->RegBus_rden) {
            if (!prev_io_rd || top->RegBus_Adr != prev_io_adr)
                top->RegBus_Dout = a9.io_read(top->RegBus_Adr);
        }
        if (top->RegBus_wren) {
            if (!prev_io_wr || top->RegBus_Adr != prev_io_adr)
                a9.io_write(top->RegBus_Adr, top->RegBus_Din);
        }
        prev_io_rd = top->RegBus_rden;
        prev_io_wr = top->RegBus_wren;
        prev_io_adr = top->RegBus_Adr;

        if (top->dbg_bad0f) bad0f++;
    };

    for (int i = 0; i < 16; i++) step();
    top->reset = 0;
    top->SSBUS_rst = 0;

    fprintf(stderr, "running %llu instructions...\n",
            (unsigned long long)max_instrs);

    // Retirement log: at each cpu_done, CS:IP already point at the NEXT
    // instruction, so the logged linear address stream equals the MAME trace
    // shifted by one line (MAME logs the address of the line being executed).
    while (a9.instr_count < max_instrs) {
        step();
        if (top->cpu_done) {
            a9.instr_count++;
            uint32_t lin = ((uint32_t)top->cpu_export_reg_cs * 16 +
                            top->cpu_export_reg_ip) & 0xFFFFF;
            if (a9.log)
                fprintf(a9.log, "%05X op=%02X ax=%04X\n", lin,
                        top->cpu_export_opcodebyte_last, top->cpu_export_reg_ax);
        }
        if (clks > max_instrs * 400 + 100000) {
            fprintf(stderr, "TIMEOUT: only %llu instrs after %llu clks\n",
                    (unsigned long long)a9.instr_count,
                    (unsigned long long)clks);
            break;
        }
    }

    fprintf(stderr,
            "done: %llu instrs, %llu clks, last POST 0x%02X, bad0f=%llu\n",
            (unsigned long long)a9.instr_count, (unsigned long long)clks,
            a9.last_post, (unsigned long long)bad0f);
    if (a9.log) fclose(a9.log);
    delete top;
    return 0;
}
