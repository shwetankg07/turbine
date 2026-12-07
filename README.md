# Turbine

Fan and power-mode control for Acer Predator and Nitro laptops, as an Omarchy bar plugin.

The bar shows the current power mode's icon, lit while the fans are forced. Left click opens both fans as live dials, the five power modes and the fan modes. Right click flips between Auto and Max.

It talks to the fans through the [Linuwu-Sense](https://github.com/0x7375646F/Linuwu-Sense) driver, so that has to be loaded.

## Install

```bash
omarchy plugin add https://github.com/shwetankg07/turbine --enable
ln -s ~/.config/omarchy/plugins/shwetankg07.turbine/fan ~/.local/bin/fan
```

The second line is optional. It puts the `fan` command on your PATH.

Fan speeds need you in the `linuwu_sense` group. Power modes write a root-only kernel file, so give it the same group once:

```bash
echo 'z /sys/firmware/acpi/platform_profile 0664 root linuwu_sense' | sudo tee /etc/tmpfiles.d/turbine.conf
sudo systemd-tmpfiles --create /etc/tmpfiles.d/turbine.conf
```

## Remove

```bash
omarchy plugin remove shwetankg07.turbine
rm -f ~/.local/bin/fan
sudo rm -f /etc/tmpfiles.d/turbine.conf
```

The kernel file keeps its group until the next reboot.

## The `fan` command

```
fan                 power mode, fan speeds and temperatures
fan auto            the firmware's own fan curve
fan max             both fans flat out
fan 60 40           cpu 60%, gpu 40% (one number sets both, 0 leaves a fan on auto)
fan mode turbo      eco, quiet, balanced, performance or turbo
fan --json          one JSON line, which is what the bar reads
```

On battery the driver only takes eco and balanced.

## Tests

```bash
bash tests/fan_test.sh
```

They run `fan` against a fake device, so your real fans are never touched.
