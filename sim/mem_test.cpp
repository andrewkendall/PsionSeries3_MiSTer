// Unit test for psion_mem with either the fast behavioral memory (`memtest`)
// or the real SDRAM controller plus a pin-level MT48LC16 model (`memreal`).
// Drives ROM word reads / SSD byte reads and checks the data comes back
// correct, validating the sd_ready settle-counter handshake. Build with
// `sim/build.sh memtest` or `sim/build.sh memreal`.
#include "Vtb_mem.h"
#include "Vtb_mem___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    Vtb_mem* top = new Vtb_mem;

    auto step = [&]() { top->clk = 0; top->eval(); top->clk = 1; top->eval(); };

    top->init = 1; top->rom_rd = 0; top->rom_word_addr = 0;
    top->ram_rd = 0; top->ram_wr = 0; top->ram_word_addr = 0; top->ram_din = 0; top->ram_be = 0;
    top->dl_active = 0; top->dl_target = 0; top->dl_wr = 0; top->dl_addr = 0; top->dl_data = 0;
    top->ssdA_rd = 0; top->ssdA_wr = 0; top->ssdA_addr = 0; top->ssdA_din = 0;
    for (int i = 0; i < 8; i++) step();
    top->init = 0;
#ifdef PSION_PIN_SDRAM
    // rtl/sdram.sv performs its JEDEC power-up sequence before ready rises.
    for (int i = 0; i < 12300; i++) step();
#else
    for (int i = 0; i < 8; i++) step();
#endif

    auto pat = [](uint32_t a) -> uint8_t { return (uint8_t)((a * 2654435761u) >> 24); };
#ifndef PSION_PIN_SDRAM
    auto& mem = top->rootp->tb_mem__DOT__sdram__DOT__mem;
    for (uint32_t a = 0; a < 0x4000; a++) mem[a] = pat(a);          // 16KB ROM pattern
#endif

    int fails = 0, tests = 0, hangs = 0;
    auto dl_write = [&](uint32_t addr, uint8_t data) {
        top->dl_addr = addr; top->dl_data = data;
        top->dl_wr = 1; step(); top->dl_wr = 0;
        int guard = 0;
        while (!top->dl_wait && guard++ < 4) step();      // let back-pressure assert
        while (top->dl_wait && guard++ < 300) step();     // wait for the write to commit
        if (top->dl_wait) hangs++;
    };

#ifdef PSION_PIN_SDRAM
    // Load through the same back-pressured byte stream used by hps_io. This
    // covers address/command/DQM generation and physical DQ tristate timing.
    top->dl_active = 1; top->dl_target = 0;
    for (uint32_t a = 0; a < 0x4000; a++) dl_write(a, pat(a));
    top->dl_active = 0;
    for (int i = 0; i < 8; i++) step();
#endif

    auto rom_read = [&](uint32_t wa) -> int {
        top->rom_word_addr = wa;
        top->rom_rd = 1; step(); top->rom_rd = 0;
        int guard = 0;
        while (!top->rom_busy && guard++ < 4) step();               // let busy assert
        while (top->rom_busy && guard++ < 300) step();              // wait for completion
        if (top->rom_busy) return -1;                               // timeout -> hang
        return top->rom_q;
    };

    auto expect = [&](uint32_t wa) {
        int got = rom_read(wa);
        int want = pat(2 * wa) | (pat(2 * wa + 1) << 8);
        tests++;
        if (got < 0) { hangs++; if (hangs <= 5) fprintf(stderr, "HANG wa=%05X\n", wa); }
        else if (got != want) { fails++; if (fails <= 20)
            fprintf(stderr, "FAIL wa=%05X got=%04X want=%04X\n", wa, got, want); }
    };

    // sequential word reads
    for (uint32_t wa = 0; wa < 0x800; wa++) expect(wa);
    // the same word read back-to-back
    for (uint32_t wa = 0x100; wa < 0x120; wa++) { expect(wa); expect(wa); }
    // pseudo-random addresses
    uint32_t r = 0x12345;
    for (int i = 0; i < 3000; i++) { r = r * 1103515245u + 12345u; expect((r >> 8) & 0x1FFF); }

    // ---- RAM read/write through the arbiter (RAM_BASE = 0x1800000) ----------
    const uint32_t RAM_BASE = 0x1800000;
    auto ram_write = [&](uint32_t wa, uint16_t data, uint8_t be) {
        top->ram_word_addr = wa; top->ram_din = data; top->ram_be = be;
        top->ram_wr = 1; step(); top->ram_wr = 0;
        int guard = 0;
        while (!top->ram_busy && guard++ < 4) step();
        while (top->ram_busy && guard++ < 300) step();
        if (top->ram_busy) { hangs++; fprintf(stderr, "RAM WHANG wa=%05X\n", wa); }
    };
    auto ram_read = [&](uint32_t wa) -> int {
        top->ram_word_addr = wa;
        top->ram_rd = 1; step(); top->ram_rd = 0;
        int guard = 0;
        while (!top->ram_busy && guard++ < 4) step();
        while (top->ram_busy && guard++ < 300) step();
        if (top->ram_busy) return -1;
        return top->ram_q;
    };
    auto ram_expect = [&](uint32_t wa, uint16_t want) {
        int got = ram_read(wa); tests++;
        if (got < 0) { hangs++; if (hangs <= 8) fprintf(stderr, "RAM RHANG wa=%05X\n", wa); }
        else if (got != want) { fails++; if (fails <= 20)
            fprintf(stderr, "RAM FAIL wa=%05X got=%04X want=%04X\n", wa, got, want); }
    };

    // full 16-bit writes, read back
    for (uint32_t wa = 0; wa < 0x400; wa++) ram_write(wa, (uint16_t)(wa ^ 0xA5A5), 0x3);
    for (uint32_t wa = 0; wa < 0x400; wa++) ram_expect(wa, (uint16_t)(wa ^ 0xA5A5));

    // byte-enable writes: seed a word, then overwrite one lane at a time
    // (be[0] writes din[7:0] into the low byte, be[1] writes din[15:8] high)
    ram_write(0x500, 0x1122, 0x3);
    ram_write(0x500, 0x0033, 0x1);      // low byte only -> 0x1133
    ram_expect(0x500, 0x1133);
    ram_write(0x500, 0x4400, 0x2);      // high byte only -> 0x4433
    ram_expect(0x500, 0x4433);
    ram_write(0x500, 0x7788, 0x3);      // both -> 0x7788
    ram_expect(0x500, 0x7788);

    // interleave RAM and ROM to exercise arbiter switching + fast-path reset
    for (uint32_t i = 0; i < 200; i++) {
        ram_write(0x800 + i, (uint16_t)(i * 7 + 1), 0x3);
        (void)rom_read(i & 0x7FF);
        ram_expect(0x800 + i, (uint16_t)(i * 7 + 1));
    }

    // ---- .sav restore path: the download (dl_target=3) writes RAM in SDRAM ----
    top->dl_active = 1; top->dl_target = 3;
    for (uint32_t a = 0; a < 0x1000; a++) dl_write(a, (uint8_t)(a * 13 + 7));
    top->dl_active = 0; top->dl_wr = 0;
    for (int i = 0; i < 8; i++) step();
    for (uint32_t wa = 0; wa < 0x800; wa++) {              // read back via the RAM port
        int got = ram_read(wa); tests++;
        int lo = (uint8_t)((2 * wa) * 13 + 7), hi = (uint8_t)((2 * wa + 1) * 13 + 7);
        int want = lo | (hi << 8);
        if (got < 0) { hangs++; }
        else if (got != want) { fails++; if (fails <= 20)
            fprintf(stderr, "SAV-RESTORE FAIL wa=%05X got=%04X want=%04X\n", wa, got, want); }
    }

    fprintf(stderr, "mem_test: %d tests, %d fails, %d hangs\n", tests, fails, hangs);
    delete top;
    return (fails || hangs) ? 1 : 0;
}
