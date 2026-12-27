class_name PartsCatalog
extends RefCounted
## Katalog part drone (100% sandbox, tanpa harga/kunci per part).
## Satuan: massa kg, ukuran m, tegangan V, arus A, resistansi ohm, gaya N.
## Model propeller (dipakai compute_drone_metrics, n = putaran/detik):
##   thrust = kt_coeff * RHO * n^2 * D^4   (N)
##   torsi  = kq_coeff * RHO * n^2 * D^5   (Nm)

const OPTIONAL_NONE: Dictionary = {
	"camera": "cam_none",
	"vtx": "vtx_none",
	"payload": "none",
}

const RHO := 1.225
const GRAVITY := 9.81
const USABLE_CAPACITY := 0.8
## Koreksi rugi nyata (arus tanpa beban, manuver koreksi, sag) untuk waktu terbang.
const FLIGHT_TIME_DERATE := 0.7

const FRAMES: Dictionary = {
	"toy_plastic_e88": {"name": "Toy Plastik E-88", "mass_kg": 0.028, "arm_len_m": 0.065, "motor_count": 4, "drag_cd": 1.30, "max_prop_inch": 2.2, "durability": 0.35, "color_hex": "#e74c3c", "style": "toy", "max_cells": 1},
	"whoop_75mm_poly": {"name": "Whoop 75mm Poly", "mass_kg": 0.008, "arm_len_m": 0.0375, "motor_count": 4, "drag_cd": 1.20, "max_prop_inch": 1.65, "durability": 0.70, "color_hex": "#3498db", "style": "ducted", "max_cells": 2},
	"micro_3in_cf": {"name": "Micro 3\" Carbon", "mass_kg": 0.045, "arm_len_m": 0.068, "motor_count": 4, "drag_cd": 1.05, "max_prop_inch": 3.1, "durability": 0.65, "color_hex": "#2c3e50", "style": "x_fpv", "max_cells": 4},
	"freestyle_5in_cf": {"name": "Freestyle 5\" Carbon", "mass_kg": 0.120, "arm_len_m": 0.112, "motor_count": 4, "drag_cd": 1.10, "max_prop_inch": 5.1, "durability": 0.85, "color_hex": "#1b1b1b", "style": "x_fpv", "max_cells": 6},
	"cinewhoop_35_ducted": {"name": "Cinewhoop 3.5\" Ducted", "mass_kg": 0.135, "arm_len_m": 0.078, "motor_count": 4, "drag_cd": 1.45, "max_prop_inch": 3.5, "durability": 0.90, "color_hex": "#8e44ad", "style": "ducted", "max_cells": 6},
	"longrange_7in_cf": {"name": "Long-Range 7\" Carbon", "mass_kg": 0.160, "arm_len_m": 0.155, "motor_count": 4, "drag_cd": 1.00, "max_prop_inch": 7.2, "durability": 0.75, "color_hex": "#34495e", "style": "x_fpv", "max_cells": 6},
	"xclass_10in_cf": {"name": "X-Class 10\" Carbon", "mass_kg": 0.520, "arm_len_m": 0.220, "motor_count": 4, "drag_cd": 1.15, "max_prop_inch": 10.2, "durability": 0.92, "color_hex": "#c0392b", "style": "xclass", "max_cells": 6},
	"hexa_heavy_680mm": {"name": "Hexa Heavy 680mm", "mass_kg": 1.150, "arm_len_m": 0.340, "motor_count": 6, "drag_cd": 1.30, "max_prop_inch": 13.0, "durability": 0.88, "color_hex": "#d35400", "style": "hexa", "max_cells": 6},
	"folding_mini_gps": {"name": "Folding Mini GPS", "mass_kg": 0.062, "arm_len_m": 0.122, "motor_count": 4, "drag_cd": 0.85, "max_prop_inch": 4.8, "durability": 0.55, "color_hex": "#bdc3c7", "style": "folding", "max_cells": 2},
	"folding_pro_gps": {"name": "Folding Pro GPS", "mass_kg": 0.240, "arm_len_m": 0.190, "motor_count": 4, "drag_cd": 0.80, "max_prop_inch": 9.5, "durability": 0.65, "color_hex": "#7f8c8d", "style": "folding", "max_cells": 4},
	"industrial_quad_pro": {"name": "Industrial Quad Pro", "mass_kg": 1.350, "arm_len_m": 0.325, "motor_count": 4, "drag_cd": 1.20, "max_prop_inch": 15.2, "durability": 0.95, "color_hex": "#f1c40f", "style": "x_fpv", "max_cells": 6},
}

const MOTORS: Dictionary = {
	"brushed_716_coreless": {"name": "Coreless 716", "kv": 14000, "max_current_a": 1.8, "resistance_ohm": 0.65, "mass_kg": 0.0030, "max_thrust_n_ref": 0.16, "min_s": 1, "max_s": 1, "shaft_mm": 0.8, "type": "brushed", "color_hex": "#95a5a6"},
	"brushed_8520_coreless": {"name": "Coreless 8520", "kv": 13500, "max_current_a": 3.0, "resistance_ohm": 0.45, "mass_kg": 0.0052, "max_thrust_n_ref": 0.34, "min_s": 1, "max_s": 1, "shaft_mm": 1.0, "type": "brushed", "color_hex": "#bdc3c7"},
	"bl_0802_19000kv": {"name": "0802 19000KV", "kv": 19000, "max_current_a": 5.0, "resistance_ohm": 0.22, "mass_kg": 0.0022, "max_thrust_n_ref": 0.35, "min_s": 1, "max_s": 2, "shaft_mm": 1.0, "type": "brushless", "color_hex": "#2980b9"},
	"bl_1103_8000kv": {"name": "1103 8000KV", "kv": 8000, "max_current_a": 7.0, "resistance_ohm": 0.21, "mass_kg": 0.0038, "max_thrust_n_ref": 0.90, "min_s": 1, "max_s": 3, "shaft_mm": 1.5, "type": "brushless", "color_hex": "#16a085"},
	"bl_1404_3800kv": {"name": "1404 3800KV", "kv": 3800, "max_current_a": 15.0, "resistance_ohm": 0.16, "mass_kg": 0.0095, "max_thrust_n_ref": 3.0, "min_s": 2, "max_s": 4, "shaft_mm": 1.5, "type": "brushless", "color_hex": "#27ae60"},
	"bl_2004_2900kv": {"name": "2004 2900KV", "kv": 2900, "max_current_a": 22.0, "resistance_ohm": 0.11, "mass_kg": 0.0170, "max_thrust_n_ref": 5.0, "min_s": 3, "max_s": 4, "shaft_mm": 2.0, "type": "brushless", "color_hex": "#8e44ad"},
	"bl_2207_1950kv": {"name": "2207 1950KV", "kv": 1950, "max_current_a": 40.0, "resistance_ohm": 0.052, "mass_kg": 0.0330, "max_thrust_n_ref": 15.5, "min_s": 4, "max_s": 6, "shaft_mm": 5.0, "type": "brushless", "color_hex": "#e67e22"},
	"bl_2306_2450kv": {"name": "2306 2450KV", "kv": 2450, "max_current_a": 40.0, "resistance_ohm": 0.048, "mass_kg": 0.0325, "max_thrust_n_ref": 14.0, "min_s": 3, "max_s": 4, "shaft_mm": 5.0, "type": "brushless", "color_hex": "#d35400"},
	"bl_2806_1300kv": {"name": "2806.5 1300KV", "kv": 1300, "max_current_a": 40.0, "resistance_ohm": 0.070, "mass_kg": 0.0470, "max_thrust_n_ref": 18.0, "min_s": 4, "max_s": 6, "shaft_mm": 5.0, "type": "brushless", "color_hex": "#c0392b"},
	"bl_2212_920kv": {"name": "2212 920KV Folding", "kv": 920, "max_current_a": 18.0, "resistance_ohm": 0.110, "mass_kg": 0.0520, "max_thrust_n_ref": 8.5, "min_s": 3, "max_s": 4, "shaft_mm": 5.0, "type": "brushless", "color_hex": "#7f8c8d"},
	"bl_3115_900kv": {"name": "3115 900KV", "kv": 900, "max_current_a": 70.0, "resistance_ohm": 0.033, "mass_kg": 0.1120, "max_thrust_n_ref": 36.0, "min_s": 4, "max_s": 6, "shaft_mm": 5.0, "type": "brushless", "color_hex": "#922b21"},
	"bl_4114_400kv_heavy": {"name": "4114 400KV Heavy", "kv": 400, "max_current_a": 30.0, "resistance_ohm": 0.130, "mass_kg": 0.1480, "max_thrust_n_ref": 26.0, "min_s": 4, "max_s": 6, "shaft_mm": 4.0, "type": "brushless", "color_hex": "#f39c12"},
	"gimbal_ef_1504_quiet": {"name": "1504 EF Senyap 2400KV", "kv": 2400, "max_current_a": 7.0, "resistance_ohm": 0.200, "mass_kg": 0.0105, "max_thrust_n_ref": 1.6, "min_s": 2, "max_s": 3, "shaft_mm": 1.5, "type": "brushless", "color_hex": "#ecf0f1"},
}

const PROPELLERS: Dictionary = {
	"prop_31mm_2b": {"name": "31mm 2-Blade", "diameter_m": 0.031, "pitch_m": 0.022, "blades": 2, "mass_kg": 0.0002, "kt_coeff": 0.100, "kq_coeff": 0.0095, "max_rpm": 60000, "color_hex": "#e74c3c"},
	"prop_40mm_4b_whoop": {"name": "40mm 4-Blade Whoop", "diameter_m": 0.040, "pitch_m": 0.028, "blades": 4, "mass_kg": 0.0006, "kt_coeff": 0.165, "kq_coeff": 0.0165, "max_rpm": 55000, "color_hex": "#1abc9c"},
	"prop_55mm_2b": {"name": "55mm 2-Blade Toy", "diameter_m": 0.055, "pitch_m": 0.038, "blades": 2, "mass_kg": 0.0006, "kt_coeff": 0.105, "kq_coeff": 0.0100, "max_rpm": 32000, "color_hex": "#ecf0f1"},
	"prop_3x3x3": {"name": "3x3x3", "diameter_m": 0.0762, "pitch_m": 0.0762, "blades": 3, "mass_kg": 0.0017, "kt_coeff": 0.140, "kq_coeff": 0.0150, "max_rpm": 40000, "color_hex": "#2ecc71"},
	"prop_35x35x5_ducted": {"name": "3.5\" 5-Blade Ducted", "diameter_m": 0.0889, "pitch_m": 0.0890, "blades": 5, "mass_kg": 0.0036, "kt_coeff": 0.190, "kq_coeff": 0.0230, "max_rpm": 32000, "color_hex": "#9b59b6"},
	"prop_quiet_mini_2b": {"name": "4.7\" Senyap 2-Blade", "diameter_m": 0.120, "pitch_m": 0.066, "blades": 2, "mass_kg": 0.0024, "kt_coeff": 0.105, "kq_coeff": 0.0072, "max_rpm": 18000, "color_hex": "#dfe6e9"},
	"prop_5x43x3_freestyle": {"name": "5x4.3x3 Freestyle", "diameter_m": 0.127, "pitch_m": 0.109, "blades": 3, "mass_kg": 0.0045, "kt_coeff": 0.130, "kq_coeff": 0.0130, "max_rpm": 33000, "color_hex": "#00cec9"},
	"prop_5x36x3_smooth": {"name": "5x3.6x3 Smooth", "diameter_m": 0.127, "pitch_m": 0.091, "blades": 3, "mass_kg": 0.0040, "kt_coeff": 0.118, "kq_coeff": 0.0105, "max_rpm": 33000, "color_hex": "#fd79a8"},
	"prop_7x35x3_lr": {"name": "7x3.5x3 Long-Range", "diameter_m": 0.178, "pitch_m": 0.089, "blades": 3, "mass_kg": 0.0080, "kt_coeff": 0.105, "kq_coeff": 0.0080, "max_rpm": 22000, "color_hex": "#0984e3"},
	"prop_94x53x2_folding": {"name": "9.4x5.3 Folding", "diameter_m": 0.239, "pitch_m": 0.135, "blades": 2, "mass_kg": 0.0110, "kt_coeff": 0.100, "kq_coeff": 0.0068, "max_rpm": 11000, "color_hex": "#636e72"},
	"prop_10x5x3_heavy": {"name": "10x5x3 Heavy", "diameter_m": 0.254, "pitch_m": 0.127, "blades": 3, "mass_kg": 0.0190, "kt_coeff": 0.120, "kq_coeff": 0.0095, "max_rpm": 16000, "color_hex": "#d63031"},
	"prop_13x44x2_cf": {"name": "13x4.4 Carbon", "diameter_m": 0.330, "pitch_m": 0.112, "blades": 2, "mass_kg": 0.0200, "kt_coeff": 0.100, "kq_coeff": 0.0062, "max_rpm": 10000, "color_hex": "#2d3436"},
	"prop_15x55x2_cf": {"name": "15x5.5 Carbon", "diameter_m": 0.381, "pitch_m": 0.140, "blades": 2, "mass_kg": 0.0300, "kt_coeff": 0.100, "kq_coeff": 0.0062, "max_rpm": 8500, "color_hex": "#111111"},
}

const ESCS: Dictionary = {
	"esc_toy_brushed_5a": {"name": "Toy Brushed 5A", "continuous_a": 5.0, "burst_a": 7.0, "min_s": 1, "max_s": 1, "mass_kg": 0.0020, "efficiency": 0.80, "pwm_hz": 8000, "color_hex": "#27ae60"},
	"esc_aio_12a": {"name": "AIO 4in1 12A", "continuous_a": 12.0, "burst_a": 15.0, "min_s": 1, "max_s": 3, "mass_kg": 0.0045, "efficiency": 0.88, "pwm_hz": 48000, "color_hex": "#2980b9"},
	"esc_dji_smart_30a": {"name": "Smart ESC 30A", "continuous_a": 30.0, "burst_a": 40.0, "min_s": 2, "max_s": 4, "mass_kg": 0.0120, "efficiency": 0.93, "pwm_hz": 48000, "color_hex": "#dfe6e9"},
	"esc_4in1_35a": {"name": "4in1 35A", "continuous_a": 35.0, "burst_a": 45.0, "min_s": 2, "max_s": 6, "mass_kg": 0.0130, "efficiency": 0.92, "pwm_hz": 48000, "color_hex": "#8e44ad"},
	"esc_4in1_55a_blheli": {"name": "4in1 55A BLHeli32", "continuous_a": 55.0, "burst_a": 65.0, "min_s": 3, "max_s": 6, "mass_kg": 0.0160, "efficiency": 0.93, "pwm_hz": 96000, "color_hex": "#c0392b"},
	"esc_4in1_65a_pro": {"name": "4in1 65A Pro", "continuous_a": 65.0, "burst_a": 80.0, "min_s": 3, "max_s": 8, "mass_kg": 0.0240, "efficiency": 0.94, "pwm_hz": 96000, "color_hex": "#e17055"},
	"esc_ind_80a_heavy": {"name": "Industrial 80A", "continuous_a": 80.0, "burst_a": 100.0, "min_s": 4, "max_s": 12, "mass_kg": 0.1100, "efficiency": 0.94, "pwm_hz": 24000, "color_hex": "#fdcb6e"},
}

const FCS: Dictionary = {
	"arduino_uno_diy": {"name": "Arduino Uno DIY + MPU6050", "mcu": "ATmega328P 16MHz", "loop_hz": 250, "has_baro": false, "has_gps": false, "has_mag": false, "has_optical_flow": false, "mass_kg": 0.034, "pins_available": ["D0", "D2", "D3", "D5", "D6", "D9", "D10", "D11", "A0", "A4", "A5"], "voltage_in": [7.0, 12.0], "difficulty_label": "Sulit (wiring manual)", "color_hex": "#00979d", "supports_acro": true, "supports_rth": false},
	"arduino_nano_mpu6050": {"name": "Arduino Nano + MPU6050", "mcu": "ATmega328P 16MHz", "loop_hz": 250, "has_baro": false, "has_gps": false, "has_mag": false, "has_optical_flow": false, "mass_kg": 0.010, "pins_available": ["D0", "D2", "D3", "D5", "D6", "D9", "D10", "D11", "A0", "A4", "A5"], "voltage_in": [7.0, 12.0], "difficulty_label": "Sulit (wiring manual)", "color_hex": "#006d75", "supports_acro": true, "supports_rth": false},
	"esp32_wifi_fc": {"name": "ESP32 WiFi FC", "mcu": "ESP32 240MHz", "loop_hz": 500, "has_baro": true, "has_gps": false, "has_mag": false, "has_optical_flow": false, "mass_kg": 0.007, "pins_available": ["GPIO12", "GPIO13", "GPIO14", "GPIO15", "GPIO21", "GPIO22", "GPIO16", "GPIO17"], "voltage_in": [3.3, 8.4], "difficulty_label": "Menengah", "color_hex": "#2d3436", "supports_acro": false, "supports_rth": false},
	"stm32_f405_fpv": {"name": "F405 FPV", "mcu": "STM32F405 168MHz", "loop_hz": 4000, "has_baro": true, "has_gps": false, "has_mag": false, "has_optical_flow": false, "mass_kg": 0.008, "pins_available": ["M1", "M2", "M3", "M4", "M5", "M6", "TX1", "RX1", "TX2", "RX2", "SDA", "SCL"], "voltage_in": [3.0, 26.0], "difficulty_label": "Menengah", "color_hex": "#0984e3", "supports_acro": true, "supports_rth": false},
	"stm32_f722_pro": {"name": "F722 Pro", "mcu": "STM32F722 216MHz", "loop_hz": 8000, "has_baro": true, "has_gps": false, "has_mag": false, "has_optical_flow": false, "mass_kg": 0.009, "pins_available": ["M1", "M2", "M3", "M4", "M5", "M6", "M7", "M8", "TX1", "RX1", "TX2", "RX2", "SDA", "SCL"], "voltage_in": [7.0, 26.0], "difficulty_label": "Mahir", "color_hex": "#6c5ce7", "supports_acro": true, "supports_rth": false},
	"stm32_h743_beast": {"name": "H743 Beast", "mcu": "STM32H743 480MHz", "loop_hz": 8000, "has_baro": true, "has_gps": true, "has_mag": true, "has_optical_flow": false, "mass_kg": 0.022, "pins_available": ["M1", "M2", "M3", "M4", "M5", "M6", "M7", "M8", "TX1", "RX1", "TX2", "RX2", "SDA", "SCL", "CAN_H", "CAN_L"], "voltage_in": [7.0, 36.0], "difficulty_label": "Mahir", "color_hex": "#d63031", "supports_acro": true, "supports_rth": true},
	"smart_gps_fc_mini": {"name": "Smart GPS FC Mini", "mcu": "SoC terintegrasi", "loop_hz": 2000, "has_baro": true, "has_gps": true, "has_mag": true, "has_optical_flow": true, "mass_kg": 0.012, "pins_available": ["M1", "M2", "M3", "M4"], "voltage_in": [6.0, 13.0], "difficulty_label": "Pemula", "color_hex": "#b2bec3", "supports_acro": false, "supports_rth": true},
	"smart_gps_fc_pro_oa": {"name": "Smart GPS FC Pro OA", "mcu": "SoC terintegrasi + vision", "loop_hz": 4000, "has_baro": true, "has_gps": true, "has_mag": true, "has_optical_flow": true, "has_obstacle_avoid": true, "mass_kg": 0.028, "pins_available": ["M1", "M2", "M3", "M4", "CAM", "GIMBAL"], "voltage_in": [6.0, 18.0], "difficulty_label": "Pemula", "color_hex": "#636e72", "supports_acro": false, "supports_rth": true},
}

const BATTERIES: Dictionary = {
	"lipo_1s_300mah": {"name": "1S 300mAh", "cells": 1, "capacity_mah": 300, "c_rating": 40, "internal_res_mohm_per_cell": 45.0, "mass_kg": 0.0085, "nominal_v": 3.7, "full_v": 4.2, "empty_v": 3.3, "color_hex": "#74b9ff"},
	"lipo_1s_600mah": {"name": "1S 600mAh", "cells": 1, "capacity_mah": 600, "c_rating": 30, "internal_res_mohm_per_cell": 40.0, "mass_kg": 0.016, "nominal_v": 3.7, "full_v": 4.2, "empty_v": 3.3, "color_hex": "#0984e3"},
	"lipo_1s_1800mah_toy": {"name": "1S 1800mAh Toy", "cells": 1, "capacity_mah": 1800, "c_rating": 10, "internal_res_mohm_per_cell": 70.0, "mass_kg": 0.040, "nominal_v": 3.7, "full_v": 4.2, "empty_v": 3.3, "color_hex": "#636e72"},
	"lipo_2s_850mah": {"name": "2S 850mAh", "cells": 2, "capacity_mah": 850, "c_rating": 60, "internal_res_mohm_per_cell": 18.0, "mass_kg": 0.050, "nominal_v": 7.4, "full_v": 8.4, "empty_v": 6.6, "color_hex": "#00b894"},
	"lipo_3s_1300mah": {"name": "3S 1300mAh", "cells": 3, "capacity_mah": 1300, "c_rating": 75, "internal_res_mohm_per_cell": 9.0, "mass_kg": 0.115, "nominal_v": 11.1, "full_v": 12.6, "empty_v": 9.9, "color_hex": "#fdcb6e"},
	"lipo_4s_1500mah_100c": {"name": "4S 1500mAh 100C", "cells": 4, "capacity_mah": 1500, "c_rating": 100, "internal_res_mohm_per_cell": 4.0, "mass_kg": 0.180, "nominal_v": 14.8, "full_v": 16.8, "empty_v": 13.2, "color_hex": "#e17055"},
	"lipo_6s_1300mah_120c": {"name": "6S 1300mAh 120C", "cells": 6, "capacity_mah": 1300, "c_rating": 120, "internal_res_mohm_per_cell": 3.5, "mass_kg": 0.215, "nominal_v": 22.2, "full_v": 25.2, "empty_v": 19.8, "color_hex": "#d63031"},
	"lipo_6s_4200mah_lr": {"name": "6S 4200mAh", "cells": 6, "capacity_mah": 4200, "c_rating": 60, "internal_res_mohm_per_cell": 4.0, "mass_kg": 0.610, "nominal_v": 22.2, "full_v": 25.2, "empty_v": 19.8, "color_hex": "#6c5ce7"},
	"liion_6s_4000mah_21700": {"name": "6S 4000mAh Li-Ion 21700", "cells": 6, "capacity_mah": 4000, "c_rating": 10, "internal_res_mohm_per_cell": 18.0, "mass_kg": 0.430, "nominal_v": 21.6, "full_v": 25.2, "empty_v": 16.8, "color_hex": "#00cec9"},
	"lipo_6s_10000mah_heavy": {"name": "6S 10000mAh Heavy", "cells": 6, "capacity_mah": 10000, "c_rating": 30, "internal_res_mohm_per_cell": 2.5, "mass_kg": 1.300, "nominal_v": 22.2, "full_v": 25.2, "empty_v": 19.8, "color_hex": "#2d3436"},
	"smart_2s_2453mah_mini": {"name": "Smart 2S 2453mAh", "cells": 2, "capacity_mah": 2453, "c_rating": 8, "internal_res_mohm_per_cell": 30.0, "mass_kg": 0.082, "nominal_v": 7.38, "full_v": 8.7, "empty_v": 6.6, "color_hex": "#b2bec3"},
	"smart_4s_5000mah_pro": {"name": "Smart 4S 5000mAh", "cells": 4, "capacity_mah": 5000, "c_rating": 15, "internal_res_mohm_per_cell": 9.0, "mass_kg": 0.335, "nominal_v": 15.4, "full_v": 17.6, "empty_v": 13.2, "color_hex": "#535c68"},
}

const CAMERAS: Dictionary = {
	"cam_none": {"name": "Tanpa Kamera", "mass_kg": 0.0, "fov_deg": 0.0, "noise_level": 0.0, "night_boost": 0.0, "stabilized": false, "color_hex": "#000000", "power_w": 0.0},
	"cam_toy_480p": {"name": "Toy 480p", "mass_kg": 0.004, "fov_deg": 75.0, "noise_level": 0.60, "night_boost": 0.0, "stabilized": false, "color_hex": "#636e72", "power_w": 0.4},
	"cam_analog_1200tvl": {"name": "Analog 1200TVL", "mass_kg": 0.006, "fov_deg": 155.0, "noise_level": 0.35, "night_boost": 0.30, "stabilized": false, "color_hex": "#2d3436", "power_w": 0.8},
	"cam_hd_digital_o3": {"name": "HD Digital", "mass_kg": 0.020, "fov_deg": 155.0, "noise_level": 0.08, "night_boost": 0.40, "stabilized": false, "color_hex": "#0984e3", "power_w": 3.0},
	"cam_cinema_4k_gimbal": {"name": "4K Cinema + Gimbal", "mass_kg": 0.085, "fov_deg": 84.0, "noise_level": 0.03, "night_boost": 0.50, "stabilized": true, "color_hex": "#dfe6e9", "power_w": 6.0},
	"cam_thermal_dual": {"name": "Thermal Dual", "mass_kg": 0.180, "fov_deg": 61.0, "noise_level": 0.12, "night_boost": 1.0, "stabilized": true, "color_hex": "#e84393", "power_w": 7.0},
}

const VTXS: Dictionary = {
	"vtx_none": {"name": "Tanpa VTX", "mass_kg": 0.0, "range_m": 0, "power_mw": 0, "latency_ms": 0, "static_type": "digital", "color_hex": "#000000"},
	"vtx_wifi_24g_toy": {"name": "WiFi 2.4G Toy", "mass_kg": 0.003, "range_m": 40, "power_mw": 50, "latency_ms": 180, "static_type": "wifi", "color_hex": "#636e72"},
	"vtx_analog_600mw": {"name": "Analog 600mW", "mass_kg": 0.007, "range_m": 1500, "power_mw": 600, "latency_ms": 15, "static_type": "analog", "color_hex": "#e17055"},
	"vtx_analog_1200mw": {"name": "Analog 1.2W", "mass_kg": 0.018, "range_m": 4000, "power_mw": 1200, "latency_ms": 15, "static_type": "analog", "color_hex": "#d63031"},
	"vtx_digital_hd_1w": {"name": "Digital HD 1W", "mass_kg": 0.028, "range_m": 8000, "power_mw": 1000, "latency_ms": 30, "static_type": "digital", "color_hex": "#0984e3"},
	"vtx_pro_ocusync_style": {"name": "Pro Link HD", "mass_kg": 0.015, "range_m": 12000, "power_mw": 400, "latency_ms": 120, "static_type": "digital", "color_hex": "#dfe6e9"},
}

const RECEIVERS: Dictionary = {
	"rx_wifi_udp_builtin": {"name": "WiFi UDP Built-in", "mass_kg": 0.0, "max_range_m": 60, "update_hz": 50, "packet_loss_factor": 0.08},
	"rx_toy_24g_clone": {"name": "Toy 2.4G Clone", "mass_kg": 0.0015, "max_range_m": 80, "update_hz": 100, "packet_loss_factor": 0.05},
	"rx_elrs_24g": {"name": "ELRS 2.4GHz", "mass_kg": 0.0015, "max_range_m": 10000, "update_hz": 500, "packet_loss_factor": 0.005},
	"rx_crossfire_915": {"name": "Crossfire 915MHz", "mass_kg": 0.0030, "max_range_m": 30000, "update_hz": 150, "packet_loss_factor": 0.003},
	"rx_pro_link": {"name": "Pro Link", "mass_kg": 0.0040, "max_range_m": 12000, "update_hz": 250, "packet_loss_factor": 0.004},
}

const PAYLOADS: Dictionary = {
	"none": {"name": "Tanpa Payload", "mass_kg": 0.0, "damage_bonus": 0.0, "blast_radius_m": 0.0, "ammo_count": 0, "reusable": true, "color_hex": "#000000"},
	"bumper": {"name": "Bumper Pelindung", "mass_kg": 0.015, "damage_bonus": 0.0, "blast_radius_m": 0.0, "ammo_count": 0, "reusable": true, "color_hex": "#55efc4"},
	"smoke_pod": {"name": "Smoke Pod Warna", "mass_kg": 0.060, "damage_bonus": 0.0, "blast_radius_m": 0.0, "ammo_count": 3, "reusable": true, "color_hex": "#a29bfe"},
	"firecracker_drop": {"name": "Penjatuh Petasan (game)", "mass_kg": 0.080, "damage_bonus": 15.0, "blast_radius_m": 1.5, "ammo_count": 4, "reusable": true, "color_hex": "#ff7675"},
	"kinetic_spike": {"name": "Kinetic Spike (game)", "mass_kg": 0.150, "damage_bonus": 60.0, "blast_radius_m": 0.3, "ammo_count": 0, "reusable": true, "color_hex": "#b2bec3"},
	"he_warhead": {"name": "HE Warhead (game)", "mass_kg": 0.500, "damage_bonus": 400.0, "blast_radius_m": 8.0, "ammo_count": 1, "reusable": false, "color_hex": "#6ab04c"},
}


static func get_slot_names() -> Array:
	return ["frame", "motor", "propeller", "esc", "fc", "battery", "camera", "vtx", "receiver", "payload"]


static func _table(slot: String) -> Dictionary:
	match slot:
		"frame": return FRAMES
		"motor": return MOTORS
		"propeller": return PROPELLERS
		"esc": return ESCS
		"fc": return FCS
		"battery": return BATTERIES
		"camera": return CAMERAS
		"vtx": return VTXS
		"receiver": return RECEIVERS
		"payload": return PAYLOADS
	return {}


static func get_part(slot: String, part_id: String) -> Dictionary:
	var table: Dictionary = _table(slot)
	if not table.has(part_id):
		return {}
	var part: Dictionary = table[part_id].duplicate(true)
	part["id"] = part_id
	part["slot"] = slot
	return part


static func get_all_in_slot(slot: String) -> Array:
	var result: Array = []
	for part_id in _table(slot):
		result.append(get_part(slot, part_id))
	return result


## Arus per motor (A) dan thrust (N) pada putaran n (rps), model motor DC.
static func _motor_point(motor: Dictionary, prop: Dictionary, n: float) -> Dictionary:
	var d: float = prop["diameter_m"]
	var kv: float = motor["kv"]
	var r: float = motor["resistance_ohm"]
	var torque: float = float(prop["kq_coeff"]) * RHO * n * n * pow(d, 5)
	var current: float = torque / (60.0 / (TAU * kv))
	var voltage: float = n * 60.0 / kv + current * r
	var thrust: float = float(prop["kt_coeff"]) * RHO * n * n * pow(d, 4)
	return {"current": current, "voltage": voltage, "thrust": thrust}


## Cari rps tertinggi yang tidak melewati batas tegangan, arus, rpm, atau thrust.
static func _solve_rps(motor: Dictionary, prop: Dictionary, v_max: float, i_max: float, t_max: float) -> float:
	var lo: float = 0.0
	var hi: float = float(prop["max_rpm"]) / 60.0
	for _i in range(40):
		var mid: float = (lo + hi) * 0.5
		var p: Dictionary = _motor_point(motor, prop, mid)
		if p["voltage"] > v_max or p["current"] > i_max or p["thrust"] > t_max:
			hi = mid
		else:
			lo = mid
	return lo


static func compute_drone_metrics(config: Dictionary) -> Dictionary:
	var parts: Dictionary = config.get("parts", {})
	var found: Dictionary = {}
	var errors: Array = []
	for slot in get_slot_names():
		var part: Dictionary = get_part(slot, str(parts.get(slot, "")))
		if part.is_empty():
			errors.append("Part tidak dikenal/kosong: " + str(slot))
		found[slot] = part
	for slot in ["frame", "motor", "propeller", "esc", "fc", "battery"]:
		if found[slot].is_empty():
			return {"valid": false, "errors": errors}

	var frame: Dictionary = found["frame"]
	var motor: Dictionary = found["motor"]
	var prop: Dictionary = found["propeller"]
	var esc: Dictionary = found["esc"]
	var battery: Dictionary = found["battery"]
	var motor_count: int = maxi(int(config.get("motor_count", frame["motor_count"])), 1)

	var mass: float = 0.0
	for slot in get_slot_names():
		var qty: int = motor_count if (slot == "motor" or slot == "propeller") else 1
		mass += float(found[slot].get("mass_kg", 0.0)) * qty

	var cells: int = battery["cells"]
	var nominal_v: float = battery["nominal_v"]
	var pack_res: float = float(battery["internal_res_mohm_per_cell"]) * cells / 1000.0
	var esc_eff: float = esc["efficiency"]
	var i_limit: float = minf(motor["max_current_a"], esc["burst_a"])
	var t_limit: float = float(motor["max_thrust_n_ref"]) * 1.15

	# Full throttle, termasuk voltage sag baterai (iterasi teredam).
	var v_load: float = nominal_v
	var rps_max: float = 0.0
	var point: Dictionary = {}
	var total_current: float = 0.0
	for _i in range(12):
		rps_max = _solve_rps(motor, prop, v_load, i_limit, t_limit)
		point = _motor_point(motor, prop, rps_max)
		total_current = float(point["current"]) * float(point["voltage"]) * motor_count / (v_load * esc_eff)
		v_load = 0.5 * v_load + 0.5 * maxf(nominal_v - total_current * pack_res, nominal_v * 0.6)
	var thrust_max: float = float(point["thrust"]) * motor_count
	var twr: float = thrust_max / maxf(mass * GRAVITY, 0.001)

	# Perkiraan waktu hover (80% kapasitas).
	var hover_thrust: float = mass * GRAVITY / motor_count
	var hover_rps: float = _solve_rps(motor, prop, nominal_v, i_limit, hover_thrust)
	var hover: Dictionary = _motor_point(motor, prop, hover_rps)
	var avionics_w: float = 0.6 + float(found["camera"].get("power_w", 0.0)) + float(found["vtx"].get("power_mw", 0)) * 0.004
	var hover_current: float = (float(hover["current"]) * float(hover["voltage"]) * motor_count / esc_eff + avionics_w) / nominal_v
	var flight_min: float = 0.0
	if twr > 1.0:
		flight_min = float(battery["capacity_mah"]) / 1000.0 * USABLE_CAPACITY / hover_current * 60.0 * FLIGHT_TIME_DERATE

	var supply_a: float = float(battery["capacity_mah"]) / 1000.0 * float(battery["c_rating"])
	var battery_ok: bool = supply_a >= total_current
	var esc_voltage_ok: bool = cells >= int(esc["min_s"]) and cells <= int(esc["max_s"])
	var motor_voltage_ok: bool = cells >= int(motor["min_s"]) and cells <= int(motor["max_s"])
	var frame_ok: bool = cells <= int(frame["max_cells"])
	var prop_ok: bool = float(prop["diameter_m"]) / 0.0254 <= float(frame["max_prop_inch"]) + 0.05
	var esc_current_ok: bool = float(esc["burst_a"]) >= float(point["current"]) - 0.01

	var diagonal: float = float(frame["arm_len_m"]) * 2.0
	var layout: Array = config.get("motor_layout", [])
	if not layout.is_empty():
		var radius: float = 0.0
		for entry in layout:
			var pos: Array = entry["pos"]
			radius = maxf(radius, Vector2(pos[0], pos[2]).length())
		diagonal = radius * 2.0

	return {
		"valid": errors.is_empty(),
		"errors": errors,
		"total_mass_kg": mass,
		"max_thrust_n": thrust_max,
		"twr": twr,
		"can_fly": twr > 1.1 and esc_voltage_ok and motor_voltage_ok,
		"flight_time_min": flight_min,
		"nominal_voltage_v": nominal_v,
		"hover_current_a": hover_current,
		"max_current_a": total_current,
		"max_rpm": rps_max * 60.0,
		"battery_supply_a": supply_a,
		"battery_ok": battery_ok,
		"diagonal_m": diagonal,
		"esc_voltage_ok": esc_voltage_ok,
		"motor_voltage_ok": motor_voltage_ok,
		"frame_voltage_ok": frame_ok,
		"prop_fits_frame": prop_ok,
		"esc_current_ok": esc_current_ok,
		"esc_battery_compatible": esc_voltage_ok and esc_current_ok,
	}

static func resolve_slot(slot: String) -> String:
	var s: String = slot.strip_edges().to_lower()
	match s:
		"prop", "props", "propellers":
			return "propeller"
		"batt", "bat":
			return "battery"
		"cam":
			return "camera"
		"rx":
			return "receiver"
		"flight_controller":
			return "fc"
		_:
			return s

static func normalize_parts(raw_parts: Variant) -> Dictionary:
	var src: Dictionary = raw_parts if raw_parts is Dictionary else {}
	var out: Dictionary = {}
	var opt_defaults: Dictionary = {
		"camera": "cam_none",
		"vtx": "vtx_none",
		"payload": "none",
	}
	for k in src.keys():
		var raw_key: String = str(k)
		var slot: String = resolve_slot(raw_key)
		if raw_key == slot:
			continue
		var val: Variant = src[k]
		var blank: bool = val == null or (val is String and str(val).strip_edges().is_empty())
		if not blank:
			out[slot] = val
	for k in src.keys():
		var raw_key: String = str(k)
		var slot: String = resolve_slot(raw_key)
		if raw_key != slot:
			continue
		var val: Variant = src[k]
		var blank: bool = val == null or (val is String and str(val).strip_edges().is_empty())
		if not out.has(slot) or not blank:
			out[slot] = "" if val == null else val
	for opt_slot in opt_defaults.keys():
		var cur: Variant = out.get(opt_slot, null)
		var blank: bool = cur == null or (cur is String and str(cur).strip_edges().is_empty())
		if blank:
			out[opt_slot] = opt_defaults[opt_slot]
	return out
