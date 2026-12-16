/* Copyright 2021 Glorious, LLC <salman@pcgamingrace.com>
 * Caelestia Direct Per-Key RGB extension (0xF0 Raw HID) + official VIA v13.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 2 of the License, or
 * (at your option) any later version.
 */

#include QMK_KEYBOARD_H
#include "raw_hid.h"
#include <string.h>

// clang-format off
const uint16_t PROGMEM keymaps[][MATRIX_ROWS][MATRIX_COLS] = {
    [0] = LAYOUT(
        KC_ESC,  KC_F1,   KC_F2,   KC_F3,   KC_F4,   KC_F5,   KC_F6,   KC_F7,   KC_F8,   KC_F9,   KC_F10,  KC_F11,  KC_F12,  KC_PSCR,          KC_MUTE,
        KC_GRV,  KC_1,    KC_2,    KC_3,    KC_4,    KC_5,    KC_6,    KC_7,    KC_8,    KC_9,    KC_0,    KC_MINS, KC_EQL,  KC_BSPC,          KC_DEL,
        KC_TAB,  KC_Q,    KC_W,    KC_E,    KC_R,    KC_T,    KC_Y,    KC_U,    KC_I,    KC_O,    KC_P,    KC_LBRC, KC_RBRC, KC_BSLS,          KC_PGUP,
        KC_CAPS, KC_A,    KC_S,    KC_D,    KC_F,    KC_G,    KC_H,    KC_J,    KC_K,    KC_L,    KC_SCLN, KC_QUOT,          KC_ENT,           KC_PGDN,
        KC_LSFT,          KC_Z,    KC_X,    KC_C,    KC_V,    KC_B,    KC_N,    KC_M,    KC_COMM, KC_DOT,  KC_SLSH,          KC_RSFT, KC_UP,   KC_END,
        KC_LCTL, KC_LGUI, KC_LALT,                            KC_SPC,                             KC_RALT, MO(1),   KC_RCTL, KC_LEFT, KC_DOWN, KC_RGHT
    ),

    [1] = LAYOUT(
        _______, KC_MYCM, KC_WHOM, KC_CALC, KC_MSEL, KC_MPRV, KC_MNXT, KC_MPLY, KC_MSTP, KC_MUTE, KC_VOLD, KC_VOLU, _______, _______,          _______,
        _______, RM_TOGG, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______,          _______,
        _______, _______, RM_VALU, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, QK_BOOT,          _______,
        _______, _______, RM_VALD, _______, _______, _______, _______, _______, _______, _______, _______, _______,          _______,          _______,
        _______,          _______, RM_HUEU, _______, _______, _______, NK_TOGG, _______, _______, _______, _______,          _______, RM_NEXT, _______,
        _______, _______, _______,                            _______,                            _______, _______, _______, RM_SPDD, RM_PREV, RM_SPDU
    ),

    [2] = LAYOUT(
        _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______,          _______,
        _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______,          _______,
        _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______,          _______,
        _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______,          _______,          _______,
        _______,          _______, _______, _______, _______, _______, _______, _______, _______, _______, _______,          _______, _______, _______,
        _______, _______, _______,                            _______,                            _______, _______, _______, _______, _______, _______
    ),

    [3] = LAYOUT(
        _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______,          _______,
        _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______,          _______,
        _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______,          _______,
        _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______,          _______,          _______,
        _______,          _______, _______, _______, _______, _______, _______, _______, _______, _______, _______,          _______, _______, _______,
        _______, _______, _______,                            _______,                            _______, _______, _______, _______, _______, _______
    ),
};
// clang-format on

#if defined(ENCODER_MAP_ENABLE)
const uint16_t PROGMEM encoder_map[][NUM_ENCODERS][NUM_DIRECTIONS] = {
    [0] = { ENCODER_CCW_CW(KC_VOLD, KC_VOLU) },
    [1] = { ENCODER_CCW_CW(KC_TRNS, KC_TRNS) },
    [2] = { ENCODER_CCW_CW(KC_TRNS, KC_TRNS) },
    [3] = { ENCODER_CCW_CW(KC_TRNS, KC_TRNS) }
};
#endif

// ============================================================================
// Caelestia Direct Per-Key RGB Extension (Raw HID command 0xF0)
// Coexists cleanly with official VIA v13 (all non-0xF0 packets pass through).
// ============================================================================
#ifdef RGB_MATRIX_ENABLE

#define CAELESTIA_HID_CMD         0xF0
#define CAELESTIA_SUB_QUERY       0x00
#define CAELESTIA_SUB_SET_DIRECT  0x01
#define CAELESTIA_SUB_SET_LEDS    0x02
#define CAELESTIA_WATCHDOG_MS     5000

static uint8_t  caelestia_fb[RGB_MATRIX_LED_COUNT][3];
static bool     caelestia_direct   = false;
static uint32_t caelestia_last_pkt = 0;

bool via_command_kb(uint8_t *data, uint8_t length) {
    if (length < 4 || data[0] != CAELESTIA_HID_CMD) {
        return false;
    }

    switch (data[1]) {
        case CAELESTIA_SUB_QUERY: {
            uint8_t resp[32];
            memset(resp, 0, sizeof(resp));
            resp[0] = CAELESTIA_HID_CMD;
            resp[1] = CAELESTIA_SUB_QUERY;
            resp[2] = 0x01; // protocol version
            resp[3] = RGB_MATRIX_LED_COUNT;
            resp[4] = caelestia_direct ? 1 : 0;
            raw_hid_send(resp, sizeof(resp));
            return true;
        }
        case CAELESTIA_SUB_SET_DIRECT: {
            caelestia_direct   = (data[2] != 0);
            caelestia_last_pkt = timer_read32();
            uint8_t resp[32];
            memset(resp, 0, sizeof(resp));
            resp[0] = CAELESTIA_HID_CMD;
            resp[1] = CAELESTIA_SUB_SET_DIRECT;
            resp[2] = caelestia_direct ? 1 : 0;
            raw_hid_send(resp, sizeof(resp));
            return true;
        }
        case CAELESTIA_SUB_SET_LEDS: {
            // Fire-and-forget LED batch write: [0xF0, 0x02, start, count, r0,g0,b0, ...]
            uint8_t start = data[2];
            uint8_t count = data[3];
            uint8_t max_count = (length - 4) / 3;
            if (count > max_count) {
                count = max_count;
            }
            for (uint8_t i = 0; i < count; i++) {
                uint8_t idx = start + i;
                if (idx >= RGB_MATRIX_LED_COUNT) {
                    break;
                }
                caelestia_fb[idx][0] = data[4 + i * 3 + 0];
                caelestia_fb[idx][1] = data[4 + i * 3 + 1];
                caelestia_fb[idx][2] = data[4 + i * 3 + 2];
            }
            caelestia_direct   = true;
            caelestia_last_pkt = timer_read32();
            return true;
        }
        default:
            return false;
    }
}

bool rgb_matrix_indicators_advanced_user(uint8_t led_min, uint8_t led_max) {
    if (!caelestia_direct) {
        return false;
    }
    if (timer_elapsed32(caelestia_last_pkt) > CAELESTIA_WATCHDOG_MS) {
        caelestia_direct = false;
        return false;
    }

    uint8_t val = rgb_matrix_get_val();
    for (uint8_t i = led_min; i < led_max; i++) {
        uint8_t r = (uint8_t)(((uint16_t)caelestia_fb[i][0] * val) / 255);
        uint8_t g = (uint8_t)(((uint16_t)caelestia_fb[i][1] * val) / 255);
        uint8_t b = (uint8_t)(((uint16_t)caelestia_fb[i][2] * val) / 255);
        rgb_matrix_set_color(i, r, g, b);
    }
    return false;
}

#endif
