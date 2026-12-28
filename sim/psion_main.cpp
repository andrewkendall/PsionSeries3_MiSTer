// Full-machine Verilator harness for the Psion 3a core (psion_core.sv).
//
// Serves the EPOC16 ROM through the word-wide ROM seam, services the two SSD
// pack storage ports from byte arrays, injects PS/2 key events, prints POST
// codes, and captures the native video output to PPM screenshots.
//
// Usage:
//   psion_sim --rom s3a_v3.22f_eng.bin [--frames N] [--shot frame:file.ppm]...
//             [--type frame:TEXT]... [--raw frame:code:ext:press]...
//             [--ssd-a pack.bin] [--ssd-b pack.bin] [--trace-post]
//             [--trace-exec N:file] [--dump-ram frame:file.bin]
//
// Frames are counted from VSync (66.1 Hz); ~66 frames = 1 second.

#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <deque>
#include <algorithm>
#include "Vpsion_sim_top.h"
#include "Vpsion_sim_top___024root.h"
#include "verilated.h"

// SDRAM byte layout (must match psion_mem.sv): ROM 0, SSD-A 0x800000,
// SSD-B 0x1000000, RAM 0x1800000.
static const uint32_t SD_ROM  = 0x0000000;
static const uint32_t SD_SSDA = 0x0800000;
static const uint32_t SD_SSDB = 0x1000000;
static const uint32_t SD_RAM  = 0x1800000;

struct Shot   { int frame; std::string file; };
struct Typing { int frame; std::string text; };
struct RamDump{ int frame; std::string file; };

struct Ps2Key { uint8_t code; bool shift; bool ext; };
static Ps2Key char2ps2(char c) {
    if (c >= 'a' && c <= 'z') c = c - 'a' + 'A';
    switch (c) {
        case 'A': return {0x1C,0,0}; case 'B': return {0x32,0,0};
        case 'C': return {0x21,0,0}; case 'D': return {0x23,0,0};
        case 'E': return {0x24,0,0}; case 'F': return {0x2B,0,0};
        case 'G': return {0x34,0,0}; case 'H': return {0x33,0,0};
        case 'I': return {0x43,0,0}; case 'J': return {0x3B,0,0};
        case 'K': return {0x42,0,0}; case 'L': return {0x4B,0,0};
        case 'M': return {0x3A,0,0}; case 'N': return {0x31,0,0};
        case 'O': return {0x44,0,0}; case 'P': return {0x4D,0,0};
        case 'Q': return {0x15,0,0}; case 'R': return {0x2D,0,0};
        case 'S': return {0x1B,0,0}; case 'T': return {0x2C,0,0};
        case 'U': return {0x3C,0,0}; case 'V': return {0x2A,0,0};
        case 'W': return {0x1D,0,0}; case 'X': return {0x22,0,0};
        case 'Y': return {0x35,0,0}; case 'Z': return {0x1A,0,0};
        case '0': return {0x45,0,0}; case '1': return {0x16,0,0};
        case '2': return {0x1E,0,0}; case '3': return {0x26,0,0};
        case '4': return {0x25,0,0}; case '5': return {0x2E,0,0};
        case '6': return {0x36,0,0}; case '7': return {0x3D,0,0};
        case '8': return {0x3E,0,0}; case '9': return {0x46,0,0};
        case ' ': return {0x29,0,0};
        case '\n': return {0x5A,0,0};
        case '.': return {0x49,0,0}; case ',': return {0x41,0,0};
        case '-': return {0x4E,0,0}; case '=': return {0x55,0,0};
        case '\x1b': return {0x76,0,0};             // Esc/On
        case '\x11': return {0x6B,0,1};             // Left arrow
        case '\x12': return {0x74,0,1};             // Right arrow
        case '\x13': return {0x75,0,1};             // Up arrow
        case '\x14': return {0x72,0,1};             // Down arrow
        default: return {0,0,0};
    }
}

// SSD pack backing store + 1-clk-latency port service
struct SsdBack {
    std::vector<uint8_t> mem;
    bool flash = false;
    bool present = false;
    uint32_t rd_addr = 0;
    int rd_lat = 0;
    bool load(const std::string& f) {
        FILE* fp = fopen(f.c_str(), "rb");
        if (!fp) { perror(f.c_str()); return false; }
        fseek(fp, 0, SEEK_END); long sz = ftell(fp); fseek(fp, 0, SEEK_SET);
        mem.resize(sz);
        if (fread(mem.data(), 1, sz, fp) != (size_t)sz) { fclose(fp); return false; }
        fclose(fp);
        flash = (sz >= 2) && ((mem[0] | (mem[1] << 8)) == 0xF1A5);
        present = true;
        fprintf(stderr, "SSD %s: %ld bytes, %s\n", f.c_str(), sz, flash ? "Flash" : "RAM");
        return true;
    }
};

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);

    std::string rom_file, exec_file, profile_name = "auto", ram_file, watch_text;
    uint64_t exec_n = 0, exec_from = 0;
    uint32_t watch_addr = 0xFFFFFFFF;
    int frames = 200;
    std::vector<Shot> shots;
    std::vector<Typing> types;
    std::vector<RamDump> ramdumps;
    std::vector<std::string> raw_args;
    SsdBack ssda, ssdb;
    bool trace_post = true;
    std::string audio_file;    // --audio FILE: dump s16le @ 48kHz + summarise
    int save_from = -1, save_to = -1;   // --save-at A:B: hold a RAM save over those frames
    std::string save_file;              // --save-out FILE: the bytes that save read
    uint32_t host_time = 0;             // --host-time N: MiSTer clock, seconds since 1970
    bool sav_check = false;    // --sav-check: exercise the .sav readback FSM, then exit
    int ssd_mount_frame = 0;   // 0 = mount right after reset; >0 = mount at that
                               // frame (models loading a pack from the OSD AFTER
                               // EPOC has booted — a power-on-present pack would
                               // otherwise DoorNMI before the handler exists)

    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto next = [&]() { return std::string(argv[++i]); };
        if (a == "--rom") rom_file = next();
        else if (a == "--profile") profile_name = next();
        else if (a == "--load-ram") ram_file = next();
        else if (a == "--watch-ram-text") watch_text = next();
        else if (a == "--frames") frames = atoi(next().c_str());
        else if (a == "--shot") { std::string s = next(); auto p = s.find(':');
            shots.push_back({atoi(s.substr(0,p).c_str()), s.substr(p+1)}); }
        else if (a == "--type") { std::string s = next(); auto p = s.find(':');
            types.push_back({atoi(s.substr(0,p).c_str()), s.substr(p+1)}); }
        else if (a == "--raw") raw_args.push_back(next());
        else if (a == "--dump-ram") { std::string s = next(); auto p = s.find(':');
            ramdumps.push_back({atoi(s.substr(0,p).c_str()), s.substr(p+1)}); }
        else if (a == "--ssd-a") { if (!ssda.load(next())) return 2; }
        else if (a == "--ssd-b") { if (!ssdb.load(next())) return 2; }
        else if (a == "--ssd-at") ssd_mount_frame = atoi(next().c_str());
        else if (a == "--audio") audio_file = next();
        else if (a == "--sav-check") sav_check = true;
        else if (a == "--save-at") sscanf(next().c_str(), "%d:%d", &save_from, &save_to);
        else if (a == "--save-out") save_file = next();
        else if (a == "--host-time") host_time = strtoul(next().c_str(), 0, 0);
        else if (a == "--trace-exec") { std::string s = next(); auto p = s.find(':');
            exec_n = strtoull(s.substr(0,p).c_str(), 0, 0); exec_file = s.substr(p+1); }
        else if (a == "--trace-from") exec_from = strtoull(next().c_str(), 0, 0);
        else if (a == "--watch") watch_addr = strtoul(next().c_str(), 0, 0);
        else { fprintf(stderr, "unknown arg %s\n", a.c_str()); return 2; }
    }
    if (rom_file.empty()) { fprintf(stderr, "--rom required\n"); return 2; }

    // ROM: 16-bit little-endian words (ROM_REGION16_LE)
    std::vector<uint16_t> rom(1024 * 1024, 0xFFFF);
    size_t rom_size = 0;
    {
        FILE* f = fopen(rom_file.c_str(), "rb");
        if (!f) { perror(rom_file.c_str()); return 2; }
        std::vector<uint8_t> bytes(2 * 1024 * 1024, 0xFF);
        rom_size = fread(bytes.data(), 1, bytes.size(), f);
        fclose(f);
        for (size_t i = 0; i < bytes.size() / 2; i++)
            rom[i] = bytes[2 * i] | (bytes[2 * i + 1] << 8);
        fprintf(stderr, "ROM %s: %zu bytes\n", rom_file.c_str(), rom_size);
    }

    uint8_t machine_profile = 0;
#ifdef PSION3_ORIGINAL
    if (profile_name == "auto" || profile_name == "s3") machine_profile = 5;
    else if (profile_name == "s3s") machine_profile = 6;
    else if (profile_name == "pb") machine_profile = 7;
    else { fprintf(stderr, "unknown original-Series-3 --profile %s\n", profile_name.c_str()); return 2; }
    const uint32_t ram_bytes = 256 * 1024;
    fprintf(stderr, "profile %s: 256KB RAM, 512KB direct ROM mapping\n", profile_name.c_str());
#else
    if (profile_name == "auto") machine_profile = rom_size > 0x100000 ? 1 : 0;
    else if (profile_name == "3a") machine_profile = 0;
    else if (profile_name == "3a2") machine_profile = 1;
    else if (profile_name == "pb2") machine_profile = 2;
    else if (profile_name == "3c") machine_profile = 3;
    else if (profile_name == "3mx") machine_profile = 4;
    else { fprintf(stderr, "unknown --profile %s\n", profile_name.c_str()); return 2; }
    const uint32_t ram_bytes = 0x40000u << ((machine_profile == 0) ? 1 :
                                           (machine_profile == 2) ? 2 : 3);
    fprintf(stderr, "profile %s: %uKB RAM, %s ROM mapping\n", profile_name.c_str(),
            ram_bytes >> 10, machine_profile ? "2MB" : "1MB");
#endif

    Vpsion_sim_top* top = new Vpsion_sim_top;
    top->init = 1;
    top->reset = 1;
    top->machine_profile = machine_profile;
    top->ps2_key = 0;
    top->palette_sel = 0;
    top->lcd_grid = 0;
    top->save_rd = 0; top->save_addr = 0;
#ifndef PSION3_ORIGINAL
    top->timestamp = 0;
#endif
    top->ssdA_mount = 0; top->ssdA_size = 0; top->ssdA_protect = 0;
    top->ssdB_mount = 0; top->ssdB_size = 0; top->ssdB_protect = 0;

    // preload the SDRAM model exactly like the HW layout (ROM/SSD in SDRAM)
    auto& sdmem = top->rootp->psion_sim_top__DOT__sdram__DOT__mem;
    for (size_t i = 0; i < rom.size(); i++) {
        sdmem[SD_ROM + 2*i]     = rom[i] & 0xFF;
        sdmem[SD_ROM + 2*i + 1] = rom[i] >> 8;
    }
    if (ssda.present) for (size_t i = 0; i < ssda.mem.size(); i++) sdmem[SD_SSDA + i] = ssda.mem[i];
    if (ssdb.present) for (size_t i = 0; i < ssdb.mem.size(); i++) sdmem[SD_SSDB + i] = ssdb.mem[i];
    if (!ram_file.empty()) {
        FILE* f = fopen(ram_file.c_str(), "rb");
        if (!f) { perror(ram_file.c_str()); return 2; }
        fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
        if (sz != (long)ram_bytes) {
            fprintf(stderr, "%s: RAM image is %ld bytes; profile %s requires %u\n",
                    ram_file.c_str(), sz, profile_name.c_str(), ram_bytes);
            fclose(f); return 2;
        }
        bool ram_nonzero = false;
        for (uint32_t i = 0; i < ram_bytes; i++) {
            int byte = fgetc(f);
            if (byte == EOF) { fprintf(stderr, "%s: short read\n", ram_file.c_str()); fclose(f); return 2; }
            sdmem[SD_RAM + i] = (uint8_t)byte;
            ram_nonzero |= (byte != 0);
        }
        fclose(f);
        fprintf(stderr, "RAM %s: %u bytes preloaded\n", ram_file.c_str(), ram_bytes);
    }

    FILE* execlog = nullptr;
    if (exec_n) execlog = fopen(exec_file.c_str(), "w");

    uint64_t clks = 0, instrs = 0, bad0f = 0;
    uint8_t last_post = 0xFF;

    // ---- sound capture -----------------------------------------------------
    FILE* audiolog = audio_file.empty() ? nullptr : fopen(audio_file.c_str(), "wb");
    int32_t audio_max = 0, audio_min = 0;
    uint64_t audio_nonzero = 0, audio_samples = 0;
    bool snd_enable_ever = false;        // ASIC9 control[11] SoundEnable
    uint64_t snd_enable_clks = 0;
    bool prev_au_nz = false;             // buzzer edge tracking (full clk rate)
    std::vector<uint64_t> buz_edges;     // clk of each buzzer 0<->on transition
    uint64_t ssdA_portA_reads = 0;       // psion_ssd(ssd_a) Port-A data reads
    bool prev_ssdA_memrd = false;
    bool prev_ram_rd = false, prev_ram_wr = false;

    auto step = [&]() {
        top->clk = 0; top->eval();
        top->clk = 1; top->eval();
        clks++;

        // sound: `audio` sums the A-law codec output and the 1-bit buzzer
        int16_t au = (int16_t)top->audio;
        bool au_nz = (au != 0);
        if (au_nz != prev_au_nz) { if (buz_edges.size() < 200000) buz_edges.push_back(clks); prev_au_nz = au_nz; }
        if (au != 0) audio_nonzero++;
        if (au > audio_max) audio_max = au;
        if (au < audio_min) audio_min = au;
#ifndef PSION3_ORIGINAL
        if (top->rootp->psion_sim_top__DOT__core__DOT__asic9__DOT__control & (1u << 11)) {
            snd_enable_ever = true; snd_enable_clks++;
        }
#endif
        if (audiolog && (clks % 768 == 0)) {   // 36.864MHz / 768 = 48 kHz
            fwrite(&au, 2, 1, audiolog); audio_samples++;
        }

        bool mr = top->rootp->psion_sim_top__DOT__core__DOT__ssd_a__DOT__rd_pending;
        if (mr && !prev_ssdA_memrd) ssdA_portA_reads++;   // rising edge = a Port-A read issued
        prev_ssdA_memrd = mr;

        bool ram_rd_now = top->rootp->psion_sim_top__DOT__ram_rd;
        bool ram_wr_now = top->rootp->psion_sim_top__DOT__ram_wr;
        uint32_t ram_byte = top->rootp->psion_sim_top__DOT__ram_word_addr << 1;
        if (watch_addr != 0xFFFFFFFF && (watch_addr & ~1u) == ram_byte &&
            ((ram_rd_now && !prev_ram_rd) || (ram_wr_now && !prev_ram_wr))) {
            uint16_t before = sdmem[SD_RAM + ram_byte] |
                              (sdmem[SD_RAM + ram_byte + 1] << 8);
            fprintf(stderr, "RAM %s @%06X pc=%04X:%04X instr=%llu before=%04X",
                    ram_wr_now ? "WRITE" : "READ ", ram_byte,
                    top->dbg_cs, top->dbg_ip, (unsigned long long)instrs, before);
            if (ram_wr_now)
                fprintf(stderr, " data=%04X be=%X",
                        top->rootp->psion_sim_top__DOT__ram_din,
                        top->rootp->psion_sim_top__DOT__ram_be);
            fputc('\n', stderr);
        }
        prev_ram_rd = ram_rd_now;
        prev_ram_wr = ram_wr_now;

        if (top->dbg_bad0f) bad0f++;
        if (top->dbg_done) {
            instrs++;
            if (execlog && instrs >= exec_from && instrs <= exec_n) {
                uint32_t lin = ((uint32_t)top->dbg_cs * 16 + top->dbg_ip) & 0xFFFFF;
                fprintf(execlog, "%05X op=%02X ax=%04X\n", lin, top->dbg_op, top->dbg_ax);
            }
        }
        if (trace_post && top->post_code != last_post) {
            fprintf(stderr, ">>> POST 0x%02X @clk %llu (instr %llu)\n",
                    top->post_code, (unsigned long long)clks,
                    (unsigned long long)instrs);
            last_post = top->post_code;
        }
    };

    for (int i = 0; i < 16; i++) step();
    top->init = 0;                                  // SDRAM up; ROM/RAM persist
    for (int i = 0; i < 48; i++) step();
#ifndef PSION3_ORIGINAL
    if (host_time) { top->timestamp = (1ull << 32) | host_time; step(); step(); }
#endif

    if (sav_check) {
        // .sav readback FSM check: preload a RAM pattern into the SDRAM model,
        // hold the CPU in reset, drive save_addr and read back every byte.
        for (uint32_t a = 0; a < ram_bytes; a++) sdmem[SD_RAM + a] = (uint8_t)(a * 31 + 5);
        int sfails = 0, stests = 0;
        top->save_rd = 1;
        for (uint32_t addr = 0; addr < ram_bytes; addr++) {
            top->save_addr = addr;
            int guard = 0;
            do { step(); } while (top->sav_wait && guard++ < 500);
            int got = top->save_dout, want = sdmem[SD_RAM + addr];
            stests++;
            if (got != want) { sfails++; if (sfails <= 20)
                fprintf(stderr, "SAV FAIL addr=%05X got=%02X want=%02X\n", addr, got, want); }
        }
        top->save_rd = 0;
        fprintf(stderr, "sav_check: %d bytes, %d fails\n", stests, sfails);
        delete top; return sfails ? 1 : 0;
    }

    top->reset = 0;

    // mount packs (pulse mount_stb -> door NMI sequence)
    auto mount_packs = [&]() {
        if (ssda.present) {
            top->ssdA_size = ssda.mem.size();
            top->ssdA_protect = ssda.flash;
            top->ssdA_mount = 1; step(); top->ssdA_mount = 0;
        }
        if (ssdb.present) {
            top->ssdB_size = ssdb.mem.size();
            top->ssdB_protect = ssdb.flash;
            top->ssdB_mount = 1; step(); top->ssdB_mount = 0;
        }
    };
    bool mounted_deferred = false;
    if (ssd_mount_frame == 0) mount_packs();   // present at power-on

    // video capture (960x160 active)
    std::vector<uint8_t> pix(960 * 160 * 3, 0);
    int px = 0, py = -1;
    bool prev_vs = false, prev_hs = false, in_frame = false;
    int frame = 0;
    int last_text_matches = -1;

    struct Ev { int frame; uint16_t key; };
    std::deque<Ev> evq;
    for (auto& t : types) {
        int fr = t.frame;
        for (char c : t.text) {
            Ps2Key k = char2ps2(c);
            if (!k.code) continue;
            uint16_t base = (k.ext ? 0x100 : 0) | k.code;
            if (k.shift) evq.push_back({fr, (uint16_t)(0x8000 | 0x12)});
            evq.push_back({fr,     (uint16_t)(0x8000 | base)});
            evq.push_back({fr + 3, base});
            if (k.shift) evq.push_back({fr + 3, (uint16_t)0x12});
            fr += 7;
        }
    }
    for (auto& s : raw_args) {
        int fr, code, ext, press;
        sscanf(s.c_str(), "%d:%x:%d:%d", &fr, &code, &ext, &press);
        uint16_t key = (ext ? 0x100 : 0) | (code & 0xFF) | (press ? 0x8000 : 0);
        evq.push_back({fr, key});
    }
    std::sort(evq.begin(), evq.end(),
              [](const Ev& a, const Ev& b){ return a.frame < b.frame; });
    bool ps2_toggle = false;

    // Model the save engine: one byte at a time, repeated until --save-at ends.
    std::vector<uint8_t> save_image;
    uint32_t save_pos = 0;
    auto save_service = [&]() {
        bool want = frame >= save_from && frame < save_to;
        if (want && !top->save_rd) { top->save_rd = 1; top->save_addr = save_pos = 0; save_image.clear();
            fprintf(stderr, "frame %d: save starts\n", frame); return; }
        if (!top->save_rd) return;
        if (!want) { top->save_rd = 0; fprintf(stderr, "frame %d: save ends, %zu bytes\n", frame, save_image.size());
            if (!save_file.empty()) { FILE* o = fopen(save_file.c_str(), "wb");
                fwrite(save_image.data(), 1, save_image.size(), o); fclose(o); }
            return; }
        if (!top->sav_wait) {
            if (save_image.size() < ram_bytes) save_image.push_back(top->save_dout);
            save_pos = (save_pos + 1) % ram_bytes;
            top->save_addr = save_pos;
        }
    };

    fprintf(stderr, "running %d frames...\n", frames);
    while (frame < frames) {
        step();
        save_service();

        // deferred pack insert: model loading a pack from the OSD after boot
        if (ssd_mount_frame > 0 && !mounted_deferred && frame >= ssd_mount_frame) {
            mount_packs();
            mounted_deferred = true;
            fprintf(stderr, "frame %d: pack(s) inserted\n", frame);
        }

        if (top->ce_pix_out) {
            bool de = !top->hblank && !top->vblank;
            if (!prev_hs && top->hsync) { if (in_frame) py++; px = 0; }
            if (!prev_vs && top->vsync) {
                for (auto& s : shots) if (s.frame == frame) {
                    FILE* o = fopen(s.file.c_str(), "wb");
                    fprintf(o, "P6\n960 160\n255\n");
                    fwrite(pix.data(), 1, pix.size(), o);
                    fclose(o);
                    fprintf(stderr, "frame %d -> %s\n", frame, s.file.c_str());
                }
                for (auto& d : ramdumps) if (d.frame == frame) {
                    FILE* o = fopen(d.file.c_str(), "wb");
                    for (uint32_t a = 0; a < ram_bytes; a++) {
                        uint8_t byte = sdmem[SD_RAM + a];
                        fwrite(&byte, 1, 1, o);
                    }
                    fclose(o);
                    fprintf(stderr, "frame %d ram -> %s\n", frame, d.file.c_str());
                }
                frame++;
                if (!watch_text.empty() && (frame % 5 == 0)) {
                    int matches = 0;
                    uint32_t first = 0;
                    for (uint32_t a = 0; a + watch_text.size() <= ram_bytes; a++) {
                        bool equal = true;
                        for (size_t i = 0; i < watch_text.size(); i++)
                            if (sdmem[SD_RAM + a + i] != (uint8_t)watch_text[i]) { equal = false; break; }
                        if (equal) { if (!matches) first = a; matches++; }
                    }
                    if (matches != last_text_matches) {
                        if (matches)
                            fprintf(stderr, "[f%d] RAM text '%s': %d match(es), first @%05X\n",
                                    frame, watch_text.c_str(), matches, first);
                        else
                            fprintf(stderr, "[f%d] RAM text '%s': no matches\n",
                                    frame, watch_text.c_str());
                        last_text_matches = matches;
                    }
                }
                in_frame = true; py = 0; px = 0;
                if (frame % 5 == 0)
#ifdef PSION3_ORIGINAL
                    fprintf(stderr, "[f%d] pc=%04X:%04X op=%02X ax=%04X "
                            "ist=%02X msk=%02X ctl=%04X tick=%04X/%03X a2=%02X "
                            "last=%04X wen=%d wr=%d\n",
                            frame, top->dbg_cs, top->dbg_ip, top->dbg_op, top->dbg_ax,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic1__DOT__int_status,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic1__DOT__int_mask,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic1__DOT__status,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic1__DOT__tick4_div,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic1__DOT__tick32_div,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic2__DOT__status,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic1__DOT__addr_1,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic1__DOT__wren_1,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic1__DOT__wr_stb);
#else
                    fprintf(stderr, "[f%d] pc=%04X:%04X op=%02X ax=%04X post=%02X "
                            "ist=%02X msk=%02X ctl=%04X frc1=%04X st=%04X wd=%u\n",
                            frame, top->dbg_cs, top->dbg_ip, top->dbg_op,
                            top->dbg_ax, top->post_code,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic9__DOT__int_status,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic9__DOT__int_mask,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic9__DOT__control,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic9__DOT__frc1_count,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic9__DOT__status,
                            top->rootp->psion_sim_top__DOT__core__DOT__asic9__DOT__watchdog_count);
#endif

                while (!evq.empty() && evq.front().frame <= frame) {
                    Ev e = evq.front(); evq.pop_front();
                    ps2_toggle = !ps2_toggle;
                    top->ps2_key = (ps2_toggle << 10) | ((e.key >> 15) << 9)
                                 | (((e.key >> 8) & 1) << 8) | (e.key & 0xFF);
                    for (int i = 0; i < 8; i++) step();
                    break;
                }
            }
            if (in_frame && de && py >= 0 && py < 160 && px < 960) {
                int o = (py * 960 + px) * 3;
                pix[o] = top->r; pix[o+1] = top->g; pix[o+2] = top->b;
                px++;
            }
            prev_vs = top->vsync;
            prev_hs = top->hsync;
        }
    }

    fprintf(stderr, "done: %d frames, %llu instrs, %llu clks, POST 0x%02X, bad0f=%llu\n",
            frame, (unsigned long long)instrs, (unsigned long long)clks,
            last_post, (unsigned long long)bad0f);
    if (ssda.present || ssdb.present)
        fprintf(stderr, "SSD-A: pack %s, %llu Port-A data reads\n",
                ssda.present ? (ssda.flash ? "Flash" : "RAM") : "none",
                (unsigned long long)ssdA_portA_reads);
    fprintf(stderr,
#ifdef PSION3_ORIGINAL
            "SOUND: ASIC2 buzzer audio nonzero %llu clks, range [%d..%d]%s\n",
            (unsigned long long)audio_nonzero, audio_min, audio_max,
            (audio_nonzero == 0) ? "  <-- SILENT" : "");
#else
            "SOUND: SoundEnable(control[11]) %s (%llu clks); audio nonzero %llu clks, "
            "range [%d..%d]%s\n",
            snd_enable_ever ? "SET" : "never set", (unsigned long long)snd_enable_clks,
            (unsigned long long)audio_nonzero, audio_min, audio_max,
            (audio_nonzero == 0) ? "  <-- SILENT" : "");
#endif
    if (audiolog) { fclose(audiolog);
        fprintf(stderr, "  audio -> %s (%llu samples @ 48kHz)\n",
                audio_file.c_str(), (unsigned long long)audio_samples); }
    // buzzer tone: histogram the half-period (clks between on<->off edges)
    if (buz_edges.size() >= 4) {
        std::vector<uint64_t> hp;
        for (size_t i = 1; i < buz_edges.size(); i++) hp.push_back(buz_edges[i] - buz_edges[i-1]);
        std::sort(hp.begin(), hp.end());
        uint64_t med = hp[hp.size()/2];
        double f = med ? 36864000.0 / (2.0 * med) : 0;   // clk 36.864MHz, full period = 2*halfperiod
        fprintf(stderr, "  BUZZER: %zu edges, median half-period %llu clks -> ~%.0f Hz tone "
                "(min hp %llu, max hp %llu)\n",
                buz_edges.size(), (unsigned long long)med, f,
                (unsigned long long)hp.front(), (unsigned long long)hp.back());
    }
    if (execlog) fclose(execlog);
    delete top;
    return bad0f ? 1 : 0;
}
