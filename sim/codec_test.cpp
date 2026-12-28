// Unit test for psion_codec: verifies the G.711 A-law expansion, the Port CD
// volume scaling {1,3/4,1/2,1/4}, AMPEN mute, and the saturating buzzer mix
// against a C reference (the algorithm documented from MAME codec.cpp), for
// every one of the 256 A-law byte values. Build: sim/build.sh codectest.
#include "Vtb_codec.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>

// A-law expand, transcribed from psion_codec.sv's documented codec.cpp math
static int16_t alaw_ref(uint8_t a) {
    uint8_t d = a ^ 0x55;
    int pcm = (d & 0x0F) << 4;
    int seg = (d >> 4) & 0x07;
    if      (seg == 0) pcm += 0x008;
    else if (seg == 1) pcm += 0x108;
    else               pcm = (pcm + 0x108) << (seg - 1);
    return (d & 0x80) ? (int16_t)pcm : (int16_t)(-pcm);
}
static int sat16(int v) { return v > 32767 ? 32767 : v < -32768 ? -32768 : v; }
static int codec_out_ref(int sample, int vol) {
    static const int mult[4] = {4, 3, 2, 1};   // gains 1, 3/4, 1/2, 1/4 after >>2
    return (sample * mult[vol]) >> 2;
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    Vtb_codec* top = new Vtb_codec;
    auto step = [&]() { top->clk = 0; top->eval(); top->clk = 1; top->eval(); };

    top->reset = 1; top->pcm_in = 0; top->pcm_valid = 0; top->buzzer = 0; top->portcd = 0; top->has_coden = 1;
    for (int i = 0; i < 4; i++) step();
    top->reset = 0;

    // feed an A-law byte, settle, return the signed `audio` output
    auto feed = [&](uint8_t byte, uint16_t portcd, uint8_t buzzer) -> int {
        top->portcd = portcd; top->buzzer = buzzer;
        top->pcm_in = byte; top->pcm_valid = 1; step(); top->pcm_valid = 0;
        for (int i = 0; i < 4; i++) step();     // sample + scaled + audio settle
        return (int16_t)top->audio;
    };

    int tests = 0, fails = 0;

    // 1) A-law expand: ampen=1 (bit3), vol=0 (x4 -> codec_out == sample), buzzer off
    for (int b = 0; b < 256; b++) {
        int got = feed((uint8_t)b, 0x4008, 0);
        int want = sat16(alaw_ref((uint8_t)b));
        tests++;
        if (got != want) { fails++; if (fails <= 20)
            fprintf(stderr, "ALAW FAIL byte=%02X got=%d want=%d\n", b, got, want); }
    }

    // 2) volume scaling {1,3/4,1/2,1/4} for a spread of A-law bytes
    for (int b = 0; b < 256; b += 7) {
        int sample = alaw_ref((uint8_t)b);
        for (int vol = 0; vol < 4; vol++) {
            uint16_t portcd = 0x4008 | (vol << 6);
            int got = feed((uint8_t)b, portcd, 0);
            int want = sat16(codec_out_ref(sample, vol));
            tests++;
            if (got != want) { fails++; if (fails <= 20)
                fprintf(stderr, "VOL FAIL byte=%02X vol=%d got=%d want=%d\n", b, vol, got, want); }
        }
    }

    // 3) AMPEN off (bit3=0): codec muted, output is buzzer only
    for (int b = 0; b < 256; b += 11) {
        int got0 = feed((uint8_t)b, 0x0000, 0);           // ampen off, no buzzer -> 0
        int got1 = feed((uint8_t)b, 0x0000, 1);           // ampen off, buzzer -> 6144
        tests += 2;
        if (got0 != 0)    { fails++; fprintf(stderr, "AMPEN0 FAIL byte=%02X got=%d want=0\n", b, got0); }
        if (got1 != 6144) { fails++; fprintf(stderr, "AMPENbuz FAIL byte=%02X got=%d want=6144\n", b, got1); }
    }

    // 4) saturating mix: byte 0xAA -> sample +32256; vol0 + buzzer -> 38400 clamps to 32767
    {
        int got = feed(0xAA, 0x4008, 1);
        int want = sat16(32256 + 6144);
        tests++;
        if (got != want) { fails++; fprintf(stderr, "SAT FAIL got=%d want=%d\n", got, want); }
    }

    // 5) CODEN off (bit14=0): silent on a 3a/3c, no such bit on a 3mx
    for (int b = 0; b < 256; b += 11) {
        top->has_coden = 1; int off = feed((uint8_t)b, 0x0008, 0);
        top->has_coden = 0; int mx  = feed((uint8_t)b, 0x0008, 0);
        tests += 2;
        if (off != 0) { fails++; fprintf(stderr, "CODEN FAIL byte=%02X got=%d want=0\n", b, off); }
        if (mx != sat16(alaw_ref((uint8_t)b))) { fails++; fprintf(stderr, "3MX CODEN FAIL byte=%02X got=%d\n", b, mx); }
    }

    fprintf(stderr, "codec_test: %d tests, %d fails\n", tests, fails);
    delete top;
    return fails ? 1 : 0;
}
