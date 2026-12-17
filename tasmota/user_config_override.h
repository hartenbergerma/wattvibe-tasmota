/*
  user_config_override.h - WattVibe configuration, overrides my_user_config.h

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see <http://www.gnu.org/licenses/>.
*/

#ifndef _USER_CONFIG_OVERRIDE_H_
#define _USER_CONFIG_OVERRIDE_H_

// WattVibe: only BLE GATT (smart trainer) + WiFi + Berry + Webserver are needed

// Keep USE_MI_ESP32 (do NOT #undef it): besides the Xiaomi sensor bridge it provides the Berry
// `BLE` module (be_MI32_lib.c) that WattVibe uses for scanning and for the trainer connection.
// Without it `import BLE` fails and WattVibe stays at "BLE init failed".

// Removes the drivers and features WattVibe does not use (list at the end of
// include/tasmota_configurations.h, after every block that could define them again).
#define WATTVIBE_TRIM

// Installs the WattVibe files built into the firmware (pio-tools/wattvibe_embed.py) on first start
// and whenever a firmware carries different ones; then applies wattvibe_settings.txt and restarts.
#define WATTVIBE_EMBED

#undef  MQTT_USE
#define MQTT_USE               false             // SetOption3 0

// Settings defaults for a new lamp or one reset by 7 quick power cycles. A firmware upgrade keeps
// the lamp's stored settings, so wattvibe/deploy.sh sends the same values on every deploy.
#undef  WIFI_DEFAULT_HOSTNAME
#define WIFI_DEFAULT_HOSTNAME  "wattvibe"        // Hostname wattvibe
// WIFI_CONFIG_TOOL stays WIFI_RETRY (WifiConfig 4): autoexec.be opens the setup portal when
// there is no WiFi at boot (stored WifiConfig 2 would open it on every short WiFi dropout).
#undef  SAVE_DATA
#define SAVE_DATA              0                 // SaveData 0

// The lamp's LED template, from the vendor's settings backup (IoTorero, Tasmota 14.3.0):
// GPIO6/7/5 = PWM1-3 (red, green, blue), GPIO3/4 = PWM4-5 (cold, warm white).
// MODULE USER_MODULE makes it active; tasmota_configurations_ESP32.h keeps it when USER_TEMPLATE is set.
#undef  USER_TEMPLATE
#define USER_TEMPLATE "{\"NAME\":\"IoTorero RGBCW Bulb\",\"GPIO\":[0,0,0,419,420,418,416,417,0,0,0,0,0,0,0,0,0,0,0,0,0,0],\"FLAG\":0,\"BASE\":1}"
#undef  MODULE
#define MODULE                 USER_MODULE

#endif  // _USER_CONFIG_OVERRIDE_H_
