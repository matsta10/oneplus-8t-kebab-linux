# Charging, PD and OTG

## What charges the battery

The 8T has a 2-cell (2S) pack. The bq28z610 fuel gauge shows up as `bq28z610-0` and reported 8.29 V during testing. The battery charger is an MPS MP2650 on I2C bus 5, address 0x5c. It also provides the 5 V boost for USB OTG.

The PM8150B's SMB5 charger is not the battery charger on this phone. OnePlus's own kernel only uses SMB5 for single-cell phones (`vbatt_num == 1`). On the 8T (`vbatt_num == 2`) every charging call goes to the MP2650. The SMB5 node (`&pm8150b_charger`) stays disabled in this DTB. Do not enable it: its driver programs a single-cell float voltage.

Mainline 7.2 has no MP2650 driver. `kernel/patches/0004` adds one, `mp2650-otg-regulator`.

## What the driver sets

| Setting | Value | Stock OnePlus value |
|---|---|---|
| Float voltage | 4.350 V per cell (8.70 V pack) | 4.435 V per cell |
| Charge current | 1.1 A | 1.1 A (non-PD, normal temperature) |
| Input current limit | 2 A | 2 A |
| Precharge current | 480 mA | 480 mA |
| Termination | 200 mA, done by the chip | 100 mA, done in software |
| Safety timer | 12 h, on | off |
| Chip watchdog | 40 s, kicked every 10 s | 40 s |

The float voltage is 85 mV per cell below stock on purpose. If Linux hangs or the module goes away, the watchdog expires after 40 s and the chip drops back to its power-on profile.

Safety logic:

- Charging is off at probe. It turns on 2 s later, and only if the profile reads back correctly and the fuel gauge answers.
- Temperature comes from the fuel gauge, because the MP2650's own temperature input is not wired up on this board. Charging stops below 0 °C or above 45 °C and resumes only between 2 °C and 43 °C. No gauge reading means no charging.
- A pack voltage above 8.800 V (4.40 V per cell) latches charging off.
- Any I2C error, or any register that does not read back as written, latches a fault until the module reloads. `health` then reports `Over voltage` if the pack voltage tripped it and `Unspecified failure` otherwise.
- "Stop charging" is read back. If `CHG_EN` cannot be confirmed off, the driver tries once more and then latches a fault.
- OTG only starts once `CHG_EN` is confirmed off. If enabling the boost fails, the driver undoes it and goes back to its normal charge control.
- When the driver unbinds (for example `rmmod`), it turns charging off and only then the chip's watchdog. If it cannot confirm charging is off, it leaves the watchdog on, and the chip drops back to its power-on profile within 40 s. After `rmmod` the phone does not charge until the module is loaded again.
- The driver refuses to bind unless the chip's cell-count strap says 2S.
- OTG and charging never run at the same time.

## Controls

```sh
C=/sys/class/power_supply/mp2650-charger
cat $C/status $C/health $C/hw_charge_enabled
echo 0 > $C/charging_enabled            # stop now; 1 allows it again
echo inhibit-charge > $C/charge_behaviour   # standard interface; "auto" to resume
echo 80 > $C/charge_control_end_threshold   # stop at 80 %
```

The start and end thresholds default to 75 and 100, which means no cap. In testing an end threshold of 80 was accepted and a start threshold of 10 was rejected as out of range. `hw_charge_enabled` shows what the chip is really doing.

For a phone that lives on a charger, an 80 % cap is kinder to the pack than sitting at 100 %.

## USB PD

The connector advertises two sink PDOs, 5 V/3 A and 9 V/2 A, with an 18 W operating power. With a PD charger that offers 9 V, TCPM picks 9 V. The input stays capped at 2 A and the battery side at 1.1 A, so 9 V mostly buys headroom rather than speed.

There is no fast charging. OnePlus's 65 W Warp path is run by a separate microcontroller that Linux does not drive. PPS was looked at and set aside: a direct-charge path is not possible on this board, and running PPS a little above the battery voltage would gain well under half a percentage point of efficiency at 1.1 A.

## OTG and USB-C Ethernet

The MP2650 boost drives VBUS in host mode, so bus-powered devices work, including an r8153 USB-C Ethernet adapter. The adapter works when the phone powers it. A non-PD power passthrough on the adapter flips the phone back to device mode.

The kernel also polls the Type-C controller every 500 ms while it supplies VBUS, to catch an unplug the hardware does not report. Without that, a phone that powered an adapter could stay stuck in source role and ignore a charger plugged in afterwards.

On v8 that poll dropped working OTG devices: the adapter came up, was dropped about half a second later and came back, over and over. The cause was in the Type-C driver itself. When TCPM changed the advertised current after VBUS was already on, the driver rewrote the controller's role register, which restarted its state machine. A restarted source waits for VBUS to fall to 0 V before it reports an attachment, and the MP2650 was holding VBUS at 5 V, so the controller never showed the device as attached. The poll then reported it gone, and a real unplug raised no interrupt either. Kernel v8.1 leaves the role register alone for a current change while the controller already has the device attached with the phone as the source. On the test phone with v8.1, the r8153 adapter enumerates and stays up, an unplug is detected, and the phone charges from a 9 V PD charger at about 1.05 A.

The case after a USB PD power-role swap from sink to source still writes the register and has not been tested. If a charger is ignored after using an adapter, reset the port by hand:

```sh
d=/sys/bus/platform/drivers/qcom,pmic-typec; p=c440000.spmi:pmic@2:typec@1500
echo $p > $d/unbind; sleep 2; echo $p > $d/bind
```

Unplugging the charger is always a hard stop.
