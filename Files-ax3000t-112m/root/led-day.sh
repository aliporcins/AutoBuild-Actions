#!/bin/sh
# LED day mode (07:00 cron): restore the running LED.
# AX3000T (MT7981) LED names per device tree
# target/linux/mediatek/dts/mt7981b-xiaomi-mi-router-common.dtsi:
# only two GPIO LEDs exist, both function=status --
#   blue:status   (GPIO 9,  led-running)
#   yellow:status (GPIO 10, led-boot/failsafe/upgrade)
# The AX6000 names (blue:power, yellow:power, blue:wan-online,
# yellow:wan, green:lan, green:wlan) do NOT exist on this hardware.
echo 1 > /sys/class/leds/blue:status/brightness
