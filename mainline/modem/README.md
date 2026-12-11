# Modem userspace (SDX55M)

The modem has no flash of its own: the phone loads it over PCIe at every boot.

Taken from <https://github.com/miercolesvd/nura-mi10-umi-port> (commit `0b3c6595dced044e2c965f451ee63fb66e819048`),
a port for the Xiaomi Mi 10, which has the same modem:

- `sdx55-boot.c` (there `mi10-mdm.c`, GPL-2.0): serves the boot images over
  Sahara and keeps the modem's NV file system syncs in RAM;
- `sdx55-qmi.c` (there `mi10-qmi.c`, GPL-2.0): puts the modem online and holds
  a data session;
- `tqftpserv/`: <https://github.com/linux-msm/tqftpserv> (BSD-3-Clause) with that
  port's `-v` option.

The sources are unchanged apart from file names (and the `-v` patch applied), except
that `sdx55-boot.c` also logs how much of each image the modem read.
`scripts/build-modem.sh` cross compiles them; the start scripts and units are in
`rootfs/overlay/`. The NV partitions (IMEI, RF calibration) are only ever read.

## ModemManager

`modemmanager/build.sh` builds Arch's ModemManager 1.24.2 with our patches, on the
phone. Install the `libmm-glib` and `modemmanager` packages it produces, keep
`pacman` from replacing them (`IgnorePkg = modemmanager libmm-glib`), and add the
connection once:

    nmcli con add type gsm ifname '*' con-name Tele2 gsm.apn internet

ModemManager is not enabled: `modem-start` starts it once the modem is up.
`modem-data.service` is the way to get data without it.
