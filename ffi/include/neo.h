// The emulator core (Rust) as C: see ffi/src/lib.rs.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/// A console with a cartridge in, its debugger and rewind. Use it from one thread at a time.
typedef struct NeoSession NeoSession;

#define NEO_SOUND_RATE 48000
#define NEO_THUMB_WIDTH 80
#define NEO_THUMB_HEIGHT 60

/// From JSON: {"path": a cartridge (a .neo file, or a ZIP of ROMs) or a program's source, "machine": "home" or "arcade", "region": "auto", "america",
/// "europe" or "japan", "bios": a BIOS file to have instead of MacNeo's own, "time": what the clock says, in seconds since 1970}. All but the path can be left out.
/// NULL if it can't, with why in `error` (free it with neo_string_free).
NeoSession *neo_new(const char *description, char **error);
void neo_free(NeoSession *s);
void neo_string_free(char *s);
void neo_bytes_free(uint8_t *p, size_t length);

/// Runs for at most `clocks`: 0 it did, 1 a frame ended, 2 the debugger stopped it.
int32_t neo_run(NeoSession *s, uint64_t clocks);
uint64_t neo_now(const NeoSession *s);
/// Its clocks, a second.
double neo_hz(const NeoSession *s);
double neo_refresh_rate(const NeoSession *s);
/// Whether the program's stopped the processor for good.
bool neo_crashed(const NeoSession *s);
/// The last whole frame, RGBA, until it next runs: 320 across and 224 down.
const uint32_t *neo_frame(const NeoSession *s, uint32_t *width, uint32_t *height, uint64_t *number);
/// Video memory as a picture, RGBA: "tiles", "map", "sprites", "sprite", "palette" or "screen". Free it with neo_bytes_free. NULL if there isn't one.
uint8_t *neo_picture(const NeoSession *s, const char *what, const char *arguments, uint32_t *width, uint32_t *height, size_t *length);
/// Takes the sound made since last time: 48 kHz, left and right. Says how many numbers.
size_t neo_audio(NeoSession *s, int16_t *out, size_t max);

/// Port 0 or 1; kind 0 none, 1 a joystick. The buttons are bits: up, down, left, right, a, b, c, d, start, select, coin, service, test.
void neo_input(NeoSession *s, uint32_t port, uint8_t kind, uint16_t buttons);

/// Everything else, as JSON: {"ok": …} or {"error": "…"}. With no session, the few that don't need one.
char *neo_command(NeoSession *s, const char *name, const char *arguments);
void neo_peek(const NeoSession *s, uint32_t address, uint8_t *out, size_t length);
bool neo_poke(NeoSession *s, uint32_t address, const uint8_t *data, size_t length);

/// Free it with neo_bytes_free.
uint8_t *neo_save_state(NeoSession *s, size_t *length);
/// NULL if it worked, or why it didn't.
char *neo_load_state(NeoSession *s, const uint8_t *data, size_t length);

/// What has a battery: an arcade machine's 64K, and then the 2K memory card. Free it with neo_bytes_free.
/// (A file of just 2K is loaded as a card.)
uint8_t *neo_ram(const NeoSession *s, size_t *length);
bool neo_load_ram(NeoSession *s, const uint8_t *data, size_t length);

/// A small picture of a moment there is to go back to, and when it was.
uint64_t neo_thumbnail(const NeoSession *s, size_t index, uint32_t *out);
