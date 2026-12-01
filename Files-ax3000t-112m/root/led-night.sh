#!/bin/sh
# LED night mode (22:00 cron): all LEDs off.
# AX3000T (MT7981) LED names per device tree
# target/linux/mediatek/dts/mt7981b-xiaomi-mi-router-common.dtsi:
# only two GPIO LEDs exist, both function=status --
#   blue:status   (GPIO 9,  led-running)
#   yellow:status (GPIO 10, led-boot/failsafe/upgrade)
# The AX6000 names (blue:power, yellow:power, blue:wan-online,
# yellow:wan, green:lan, green:wlan) do NOT exist on this hardware,
# so the night script only touches the two LEDs that exist.
echo 0 > /sys/class/leds/blue:status/brightness
echo 0 > /sys/class/leds/yellow:status/brightness
