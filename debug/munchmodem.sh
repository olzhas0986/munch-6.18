# munchmodem: boot the external SDX55M (no flash) on PCIe RC2, as ~/mainline's modem-start.
# mhi_pci_generic is built in and probes at ~1.2 s with sdx55_flashless=1 (bootconfig), when
# /vendor is not mounted yet: loading sbl1.mbn fails and the modem stays in PBL. Here, after
# post-fs-data, put the firmware within reach of firmware_class, bind the device again, and
# serve the other images and the NV (mdm1m9kefs*, read only) over Sahara with sdx55-boot.
# Started by init on post-fs-data (debug/munchlog.rc). Logs go to the kernel log ("munchmodem:").
export PATH=/system/bin:/vendor/bin
log() { echo "munchmodem: $*" > /dev/kmsg; }

M=/data/local/tmp/munch-modem		# sdx55-boot, sdx55-qmi (scripts/modem-build.sh)

# "shutdown" (init, on shutdown): put the modem in "shutting down" mode before the reboot.
# A modem still running across a reboot offers a RAM dump in SBL at the next boot instead
# of booting, and ignores Sahara's reset (boot76, 85, 92, 95); the stock kernel shuts it
# down first too.
if [ "$1" = shutdown ]; then
	log "shutdown: $($M/sdx55-qmi -t 2000 raw 2 0x2e 01:05 2>&1 | tr '\n' ' ')"
	sleep 2
	exit 0
fi
SDX=/vendor/firmware_mnt/image/sdx55m
LF=/data/local/tmp/munch-fw		# also used by munchwifi.sh
P=/sys/module/firmware_class/parameters/path
DEV=0002:01:00.0
DRV=/sys/bus/pci/drivers/mhi-pci-generic
RUN=/dev/munchmodem			# tmpfs: image map, NV syncs of the modem
BN=/dev/block/by-name

n=0
while [ ! -d /data/local/tmp ] && [ $n -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
[ -x $M/sdx55-boot ] || { log "no $M/sdx55-boot: push out/modem"; exit 0; }
[ -f $SDX/sbl1.mbn ] || { log "no $SDX/sbl1.mbn"; exit 0; }
[ -e /sys/bus/pci/devices/$DEV ] || { log "no $DEV on PCIe"; exit 0; }

# Defence in depth: the modem's identity and calibration must never be written.
for p in mdm1m9kefs1 mdm1m9kefs2 mdm1m9kefs3 mdm1m9kefsc mdmddr modemst1 modemst2 fsg fsc persist; do
	[ -b $BN/$p ] || continue
	blockdev --setro $BN/$p || { log "cannot make $p read-only, stop"; exit 0; }
done

mkdir -p $RUN/efs; chmod 700 $RUN
: > $RUN/images.map
for e in 6:apps.mbn 8:qdsp6sw.mbn 21:sbl1.mbn 23:aop.mbn 25:tz.mbn 29:acdb.mbn 33:hyp.mbn \
	34:mdmddr.mbn 36:multi_image_qti.mbn 37:multi_image.mbn 38:xbl_cfg.elf 40:apdp.mbn \
	41:devcfg.mbn 42:sec.elf; do
	[ -f $SDX/${e#*:} ] || { log "missing $SDX/${e#*:}"; exit 0; }
	echo "${e%%:*} $SDX/${e#*:}" >> $RUN/images.map
done
for e in 16:mdm1m9kefs1 17:mdm1m9kefs2 20:mdm1m9kefs3; do
	[ -b $BN/${e#*:} ] || { log "missing $BN/${e#*:}"; exit 0; }
	echo "${e%%:*} $BN/${e#*:}" >> $RUN/images.map
done

# The driver asks for qcom/sdx55m/sbl1.mbn.
mkdir -p $LF/qcom/sdx55m
ln -sfn $SDX/sbl1.mbn $LF/qcom/sdx55m/sbl1.mbn
n=0	# munchwifi.sh may be appending to the path at the same time: settle first
while [ $n -lt 50 ]; do
	case ",$(cat $P)," in *",$LF,"*) break ;; esac
	[ $n = 30 ] && { cur=$(cat $P); echo "${cur:+$cur,}$LF" > $P; }
	sleep 0.1; n=$((n + 1))
done
log "firmware_class.path=$(cat $P)"

# Stock downstream helpers of the esoc driver: nothing for them to drive here.
setprop ctl.stop vendor.mdm_helper

$M/sdx55-boot -M -m $RUN/images.map -e $RUN/efs &
log "sdx55-boot pid $!"

# ftrace: every QRTR packet (qrtr_pkt, our tracepoint), the MHI host events and PCIe AER,
# streamed into the munchlog directory of this boot (modem-trace.txt).
TR=/sys/kernel/tracing
LB=/data/local/tmp/munchlog
# munchlog makes this boot's directory; /dev is new on every boot, $LB/last is not
for i in $(seq 60); do [ -s /dev/munchlog.dir ] && break; sleep 0.5; done
LD=$(cat /dev/munchlog.dir 2> /dev/null)
# $M/netmgr_config.xml: laid over the stock one (bind mount, until reboot) before netmgrd
# starts, e.g. so that it leaves the modem's data format to us
NC=/vendor/etc/data/netmgr_config.xml
if [ -s $M/netmgr_config.xml ]; then
	mkdir -p /dev/munchmodem
	cp $M/netmgr_config.xml /dev/munchmodem/netmgr_config.xml
	chcon "$(ls -Zd $NC | cut -d' ' -f1)" /dev/munchmodem/netmgr_config.xml
	chmod 0644 /dev/munchmodem/netmgr_config.xml
	mount -o bind /dev/munchmodem/netmgr_config.xml $NC && log "netmgr_config.xml replaced ($(ls -Z $NC | cut -d' ' -f1))" || log "FAILED to replace netmgr_config.xml"
fi
[ -d $LD ] || LD=$M
# only on request ($M/trace): it keeps the CPU awake and writes megabytes to flash
if [ -e $M/trace ] && [ -d $TR/events ]; then
	echo 0 > $TR/tracing_on
	echo > $TR/trace
	echo 16384 > $TR/buffer_size_kb
	for e in qrtr/qrtr_pkt qrtr/qrtr_ns_message ras/aer_event; do
		[ -e $TR/events/$e/enable ] && echo 1 > $TR/events/$e/enable
	done
	[ -d $TR/events/mhi_host ] && echo 1 > $TR/events/mhi_host/enable
	# one event per transfer ring element: too many once data flows
	# one event per transfer ring element: only the data channels (IP_HW0 100/101)
	if [ -e $TR/events/mhi_host/mhi_gen_tre/enable ]; then
		echo 'ch_num >= 100' > $TR/events/mhi_host/mhi_gen_tre/filter
	fi
	echo 1 > $TR/tracing_on
	cat $TR/trace_pipe > $LD/modem-trace.txt &
	log "ftrace into $LD/modem-trace.txt: $(cat $TR/set_event 2> /dev/null | tr '\n' ' ')"
else
	log "no ftrace (touch $M/trace)"
fi

link_on() { echo on > /sys/bus/pci/devices/$DEV/power/control; }
# The probe at boot gives up without sbl1.mbn and leaves the modem alone. Never unbind a
# bound device here: after a failed firmware load that hung the phone (boot57).
if [ -e $DRV/$DEV ]; then
	log "$DEV already bound, not touching it"
else
	link_on
	# A modem left running by the boot before (or crashed) offers a RAM dump in SBL
	# instead of booting, and ignores Sahara's reset (boot76, 85, 92). Reset it while no
	# driver holds it, as 7.4's modem-start does: a reset of the root port power cycles
	# the supply that warm resets the modem; after a reset of a running modem it is the
	# second one that gives a clean boot. Only with $M/prereset: here the link did not
	# come back after it and the phone hung (boot93).
	RP=$(basename $(dirname $(readlink -f /sys/bus/pci/devices/$DEV)))
	if [ -e $M/prereset ] && [ -e /sys/bus/pci/devices/$RP/reset_subordinate ]; then
		for n in 1 2; do
			echo 1 > /sys/bus/pci/devices/$RP/reset_subordinate; r=$?
			sleep 6
			log "reset $n of $RP: status $r, $DEV vendor $(cat /sys/bus/pci/devices/$DEV/vendor 2> /dev/null), link $(cat /sys/bus/pci/devices/$RP/current_link_speed 2> /dev/null)"
		done
		link_on
	fi
	log "binding $DEV"
	echo $DEV > $DRV/bind; log "bind $DEV: status $?"
fi

# Keep the link awake while it boots (and for now for good: resume after a long sleep
# took the link down in 7.4).
i=0
while [ $i -lt 60 ]; do
	link_on
	ls -d /sys/class/*/mhi_efs > /dev/null 2>&1 && break
	sleep 1; i=$((i + 1))
done
log "mhi_efs after $i s; mhi devices: $(ls /sys/bus/mhi/devices | tr '\n' ' ')"
i=0
# $M/lateonline: stay in low power (no LTE attach, so no default bearer) until netmgrd set
# the data path up and wda_override changed it; the RIL is in $M/skip until then
[ -e $M/lateonline ] && i=30 && log "online: later (lateonline)"
while [ $i -lt 30 ]; do
	r=$($M/sdx55-qmi -t 3000 online 2>&1) && { log "online: $r"; break; }
	sleep 1; i=$((i + 1))
done
[ $i = 30 ] && [ ! -e $M/lateonline ] && log "not online after 30 tries: $r"
link_on

# The data channel (IP_HW0, mhi_hwip0) gets receive buffers only while the interface is up.
# boot58-60: the modem dropped the link while the stock RIL was setting up a data call with
# mhi_hwip0 down. With $M/nohwip, leave it down (A/B).
# The stock netmgrd (netmgr_config.xml, fusion4_5_pcie) builds rmnet_data0..7 on a physical
# device named rmnet_mhi0, the name of the downstream mhi_netdev; mhi_net calls it mhi_hwip0.
# Without the data path set up, the modem reset itself a few seconds after a client (IMS)
# started a WDS network interface (boot66, 67). netmgrd starts at ~19 s, this runs at ~12 s.
# Open the data port (IP_HW0, MHI channels 101 down / 100 up, PCIe endpoint iface 4) as
# sdx55-qmi connect does. netmgrd has qmi_dpm_enabled 0 and never does it; the modem
# went down ~12 s after imsdatadaemon's WDS start network without it (boot66, 72).
if [ ! -e $M/nodpm ]; then
	log "DPM open port: $($M/sdx55-qmi -t 3000 raw 0x2f 0x20 11:0103000000040000006500000064000000 2>&1 | tr '\n' ' ')"
	# $M/wda-early: data format (sdx55-qmi raw TLVs) set before netmgrd starts
	[ -s $M/wda-early ] && log "WDA early: $($M/sdx55-qmi -t 3000 raw 0x1a 0x20 $(cat $M/wda-early) 2>&1 | tr '\n' ' ')"
fi
# Our own data session next to netmgrd's (the 7.4 way, sdx55-qmi connect): mux 8 on
# wwan8, policy route for it, then ping. If this pings and rmnet_data0 does not, the
# data path is fine and netmgrd configures the modem differently ($M/noconnect: off).
own_session() {
	for i in $(seq 120); do
		[ -e /sys/class/net/rmnet_data0 ] && break
		# netmgrd kept stopped: nobody else makes links, go after 20 s
		[ $i -ge 20 ] && grep -q vendor.netmgrd $M/skip 2> /dev/null && break
		sleep 1
	done
	sleep 10
	cat > /dev/munchmodem/up.sh <<'EOS'
$M/rmnetctl add $PHY wwan8 8 1 2>&1
echo "rmnet links:"; $M/rmnetctl show 2>&1
ip link set wwan8 mtu ${MTU:-1500} up
ip addr add $IP/$PREFIX dev wwan8
ip route add default dev wwan8 table 1008
ip rule add oif wwan8 table 1008 pref 100
ip rule add from $IP table 1008 pref 101
echo "own session up: $IP/$PREFIX gw $GW dns $DNS1"
ip addr show wwan8; ip rule; ip route show table 1008
for t in 1 2 3; do ping -c 3 -W 2 -I wwan8 ${DNS1:-8.8.8.8}; ping -c 3 -W 2 -I wwan8 8.8.8.8; grep -E "$PHY|wwan8|rmnet_data0" /proc/net/dev; sleep 5; done
EOS
	log "own session: starting (mux 8); netmgrd's links: $($M/rmnetctl show 2>&1 | tr '\n' ' ')"
	# twice: a stopped and restarted session (Android toggling data, IMS) took the
	# modem down with the stock stack (boot88); does it alone?
	for n in 1 2; do
		M=$M PHY=$PHY timeout 60 $M/sdx55-qmi -t 10000 connect -a internet -e 4 -m 8 -H "M=$M PHY=$PHY sh /dev/munchmodem/up.sh > $LD/own-session$n.txt 2>&1" > $LD/own-connect$n.txt 2>&1
		log "own session $n: connect exited $?"
		ip rule del pref 100 2> /dev/null; ip rule del pref 101 2> /dev/null
		ip route flush table 1008 2> /dev/null; ip link del wwan8 2> /dev/null
		sleep 5
	done
}
PHY=mhi_hwip0
if [ ! -e $M/norename ] && [ -e /sys/class/net/mhi_hwip0 ]; then
	ip link set mhi_hwip0 name rmnet_mhi0 && PHY=rmnet_mhi0
	log "data device: $PHY"
fi
if [ ! -e $M/nohwip ]; then
	ip link set $PHY up && log "$PHY up" || log "cannot bring $PHY up"
fi
# $M/links: make netmgrd's rmnet links ourselves (netmgrd kept stopped): rmnet_data0..7,
# mux 1..8, plain deaggregation
if [ -e $M/links ]; then
	for n in 0 1 2 3 4 5 6 7; do
		$M/rmnetctl add $PHY rmnet_data$n $((n + 1)) 1 2>&1 | while read -r l; do log "rmnet_data$n: $l"; done
	done
	log "own rmnet links: $($M/rmnetctl show 2>&1 | tr '\n' ' ')"
fi
[ -e $M/noconnect ] || { own_session & }
# $M/wda: TLVs (sdx55-qmi raw) of a WDA set data format sent once netmgrd made its links,
# to override part of netmgrd's (boot78: its format stops the modem's downlink)
wda_override() {
	for i in $(seq 120); do [ -e /sys/class/net/rmnet_data0 ] && break; sleep 1; done
	sleep 5
	# $M/wda-extra: more requests, one per line: SVC MSG TLV...
	if [ -s $M/wda-extra ]; then
		while read -r req; do
			log "override $req: $($M/sdx55-qmi -t 3000 raw $req 2>&1 | tr '\n' ' ')"
		done < $M/wda-extra
	fi
	# with lateonline the services were not up yet when the DPM port was to be opened
	[ -e $M/lateonline ] && log "DPM open port (late): $($M/sdx55-qmi -t 3000 raw 0x2f 0x20 11:0103000000040000006500000064000000 2>&1 | tr '\n' ' ')"
	[ -s $M/wda ] && log "WDA override: $($M/sdx55-qmi -t 3000 raw 0x1a 0x20 $(cat $M/wda) 2>&1 | tr '\n' ' ')"
	# $M/rmnetflags: the flags (hex) for all of netmgrd's rmnet links
	if [ -s $M/rmnetflags ]; then
		$M/rmnetctl show | while read -r l x mux y; do
			l=${l%@*}
			r=$($M/rmnetctl flags $l $mux $(cat $M/rmnetflags) 2>&1) || log "rmnet flags $l: $r"
		done
	fi
	log "rmnet links: $($M/rmnetctl show 2>&1 | tr '\n' ' ')"
	if [ -e $M/lateonline ]; then
		log "online now: $($M/sdx55-qmi -t 3000 online 2>&1)"
		sed -i 's/vendor.qcrild2//; s/vendor.qcrild//' $M/skip
		setprop ctl.start vendor.qcrild; setprop ctl.start vendor.qcrild2
		log "RIL started, skip now: $(cat $M/skip)"
	fi
}
{ [ -s $M/wda ] || [ -s $M/rmnetflags ] || [ -s $M/wda-extra ]; } && { wda_override & }

# Trace (the modem dropped the PCIe link ~25 s after online in boot58, no SYS_ERR):
# log every change of the MDM2AP lines (TLMM 1 errfatal, 3 status), of the runtime PM of
# the link and of the MHI state.
# The stock QMI clients (RIL, IMS, data) all starting within the first ~20 s after the modem
# reached mission mode brought it down every time (boot58, 59, 61: PCIe Surprise Down ~25 s
# after online, no SYS_ERR); started one by one later, all of them together ran for 15+ min
# (boot62). Hold them for HOLD seconds after online, then start them. With $M/noril, hold
# them for good.
D=/sys/kernel/debug
[ -d $D/gpio ] || mount -t debugfs debugfs $D 2> /dev/null
MC=$(basename $(ls -d /sys/bus/pci/devices/$DEV/mhi* 2> /dev/null | head -n1) 2> /dev/null)
log "tracing: debugfs $([ -e $D/gpio ] && echo ok || echo missing), controller $MC"
log "gpio raw: $(grep -E '^ *gpio(1|3|56|57) *:' $D/gpio 2> /dev/null | tr -s ' ' | tr '\n' '|')"
NORIL="vendor.qcrild vendor.qcrild2 vendor.cnd vendor.imsqmidaemon vendor.imsdatadaemon \
	vendor.ims_rtp_daemon vendor.dataqti vendor.dataadpl vendor.port-bridge vendor.qmipriod \
	vendor.atfwd vendor.ims_rtp_daemon"
HOLD=$(cat $M/hold 2> /dev/null); HOLD=${HOLD:-0}	# seconds, $M/hold (A/B)
log "holding until ${HOLD} s after online: $NORIL"
held=""; ril_at=""
t_on=$(cut -d. -f1 /proc/uptime)
gpio() { grep -E "^ *gpio$1 *:" $D/gpio 2> /dev/null | head -n1 | grep -oE " (in|out) +(high|low)" ; }
last=""
t0=$(cut -d' ' -f1 /proc/uptime)
while :; do
	if [ -e $M/noril ] || [ $(( $(cut -d. -f1 /proc/uptime) - t_on )) -lt $HOLD ]; then
		for sv in $NORIL; do
			case "$(getprop init.svc.$sv)" in
			running|restarting)
				setprop ctl.stop $sv; log "hold: stopped $sv"
				case " $held " in *" $sv "*) ;; *) held="$held $sv" ;; esac ;;
			esac
		done
	elif [ -s $M/skip ]; then
		# services listed in $M/skip stay stopped, all the others run
		for sv in $(cat $M/skip); do
			case "$(getprop init.svc.$sv)" in
			running|restarting) setprop ctl.stop $sv; log "skip: stopped $sv" ;;
			esac
		done
	elif [ -n "$held" ]; then
		# The RIL first and alone (boot62: fine), the rest a minute later. All at once:
		# down ~18 s later even after the hold (boot63).
		now=$(cut -d. -f1 /proc/uptime)
		if [ -z "$ril_at" ]; then
			for sv in vendor.qcrild vendor.qcrild2; do setprop ctl.start $sv; done
			ril_at=$now; log "hold over: started the RIL"
		elif [ $((now - ril_at)) -ge 60 ]; then
			for sv in $held; do
				case $sv in vendor.qcrild|vendor.qcrild2) ;; *) setprop ctl.start $sv ;; esac
			done
			log "started$held"; held=""
		fi
	fi
	# for the rest of the time only look now and then: this used to start a dozen
	# processes twice a second for as long as the phone was on
	nap=0.5
	[ ! -e $M/trace ] && [ -z "$held" ] && [ $(( $(cut -d. -f1 /proc/uptime) - t_on )) -gt $((HOLD + 90)) ] && nap=30
	if [ -e $M/trace ]; then
	st="errfatal[$(gpio 1)] status[$(gpio 3)] rpm[$(cat /sys/bus/pci/devices/$DEV/power/control 2> /dev/null)/$(cat /sys/bus/pci/devices/$DEV/power/runtime_status 2> /dev/null)] pci[$(cat /sys/bus/pci/devices/$DEV/power_state 2> /dev/null) $(cat /sys/bus/pci/devices/$DEV/current_link_speed 2> /dev/null)]"
	[ "$st" != "$last" ] && { log "state: $st"; last=$st; }
	# netmgrd and the data stack log to files only root can read: copy them now and then
	n_copy=$(( ${n_copy:-0} + 1 ))
	if [ $((n_copy % 20)) = 1 ]; then
		mkdir -p $LD/vendor-data
		for d in /data/vendor/netmgr /data/vendor/dataqti; do	# not radio: ICCIDs
			[ -d $d ] && cp -r $d $LD/vendor-data/ 2> /dev/null
		done
		{ ip -d link; ip addr; ip rule; ip route show table all; cat /proc/net/dev; ls /sys/class/net/rmnet_data0/ 2> /dev/null; } > $LD/vendor-data/net.txt 2>&1
		chmod -R a+rX $LD/vendor-data; chmod a+r $LD/modem-trace.txt 2> /dev/null
	fi
	fi
	# RAM dump of a crashed modem (mhi_pci_generic.sdx55_rddm_mb): save it, then free it
	for c in /sys/class/devcoredump/devcd*; do
		[ -e $c/data ] || continue
		f=$LD/modem-rddm-$(cut -d. -f1 /proc/uptime).bin
		log "devcoredump $(readlink -f $c/failing_device) -> $f"
		cat $c/data > $f; echo 1 > $c/data
		log "saved $(stat -c %s $f) bytes"
	done
	sleep $nap
done
