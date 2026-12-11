// nlscan: dump what the kernel's cfg80211 knows, over plain generic netlink (no libnl, no
// root: GET_SCAN, GET_WIPHY and GET_REG are unprivileged dumps). For debugging Wi-Fi on the
// phone below the Android framework.
//   nlscan scan [ifname]   BSS cache: bssid, MHz, dBm, age, status, SSID (from the IEs)
//   nlscan chans           channels of every wiphy with their flags
//   nlscan reg             regulatory domain(s)
// Build: scripts/nlscan.sh (NDK, static).
#include <errno.h>
#include <linux/genetlink.h>
#include <linux/netlink.h>
#include <linux/nl80211.h>
#include <net/if.h>
#include <stdint.h>
#include <stdio.h>
#include <time.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static int sk;
static unsigned int seq = 1;

#define ATTR_OK(a, len) ((len) >= (int)sizeof(struct nlattr) && (a)->nla_len >= sizeof(struct nlattr) && (a)->nla_len <= (len))
#define ATTR_NEXT(a, len) ((len) -= NLA_ALIGN((a)->nla_len), (struct nlattr *)((char *)(a) + NLA_ALIGN((a)->nla_len)))
#define ATTR_DATA(a) ((void *)((char *)(a) + NLA_HDRLEN))
#define ATTR_LEN(a) ((int)(a)->nla_len - NLA_HDRLEN)
#define ATTR_TYPE(a) ((a)->nla_type & NLA_TYPE_MASK)

static void parse(struct nlattr *tb[], int max, void *data, int len)
{
	memset(tb, 0, sizeof(*tb) * (max + 1));
	for (struct nlattr *a = data; ATTR_OK(a, len); a = ATTR_NEXT(a, len))
		if (ATTR_TYPE(a) <= max)
			tb[ATTR_TYPE(a)] = a;
}

static uint32_t u32(struct nlattr *a) { return *(uint32_t *)ATTR_DATA(a); }

static int put_attr(char *buf, int off, int type, const void *data, int len)
{
	struct nlattr *a = (struct nlattr *)(buf + off);
	a->nla_type = type;
	a->nla_len = NLA_HDRLEN + len;
	memcpy(ATTR_DATA(a), data, len);
	return off + NLA_ALIGN(a->nla_len);
}

static int send_genl(int family, int cmd, int flags, int attr_type, const void *attr, int attr_len)
{
	char buf[256] = {0};
	struct nlmsghdr *nh = (struct nlmsghdr *)buf;
	struct genlmsghdr *gh = NLMSG_DATA(nh);
	int off = NLMSG_HDRLEN + GENL_HDRLEN;

	if (attr_type)
		off = put_attr(buf, off, attr_type, attr, attr_len);
	nh->nlmsg_len = off;
	nh->nlmsg_type = family;
	nh->nlmsg_flags = NLM_F_REQUEST | flags;
	nh->nlmsg_seq = seq++;
	gh->cmd = cmd;
	gh->version = 1;
	return send(sk, buf, off, 0) < 0 ? -errno : 0;
}

typedef void (*msg_cb)(struct genlmsghdr *gh, int len);

static int recv_all(msg_cb cb)
{
	static char buf[1 << 16];

	for (;;) {
		int n = recv(sk, buf, sizeof(buf), 0);
		if (n < 0)
			return -errno;
		for (struct nlmsghdr *nh = (void *)buf; NLMSG_OK(nh, n); nh = NLMSG_NEXT(nh, n)) {
			if (nh->nlmsg_type == NLMSG_DONE)
				return 0;
			if (nh->nlmsg_type == NLMSG_ERROR) {
				int err = ((struct nlmsgerr *)NLMSG_DATA(nh))->error;
				if (err)
					fprintf(stderr, "netlink error %d (%s)\n", err, strerror(-err));
				return err;
			}
			cb(NLMSG_DATA(nh), nh->nlmsg_len - NLMSG_HDRLEN);
			if (!(nh->nlmsg_flags & NLM_F_MULTI))
				return 0;
		}
	}
}

static int family_id;
static void family_cb(struct genlmsghdr *gh, int len)
{
	struct nlattr *tb[CTRL_ATTR_MAX + 1];
	parse(tb, CTRL_ATTR_MAX, (char *)gh + GENL_HDRLEN, len - GENL_HDRLEN);
	if (tb[CTRL_ATTR_FAMILY_ID])
		family_id = *(uint16_t *)ATTR_DATA(tb[CTRL_ATTR_FAMILY_ID]);
}

/* ---- scan ---- */
static int nbss;
static void print_ssid(const uint8_t *ie, int len)
{
	while (len >= 2 && ie[1] + 2 <= len) {
		if (ie[0] == 0) {
			putchar('"');
			for (int i = 0; i < ie[1]; i++)
				putchar(ie[2 + i] >= 0x20 && ie[2 + i] < 0x7f ? ie[2 + i] : '?');
			printf("\"(%d)", ie[1]);
			return;
		}
		len -= ie[1] + 2;
		ie += ie[1] + 2;
	}
	printf("<no SSID IE>");
}

static void scan_cb(struct genlmsghdr *gh, int len)
{
	struct nlattr *tb[NL80211_ATTR_MAX + 1], *b[NL80211_BSS_MAX + 1];

	parse(tb, NL80211_ATTR_MAX, (char *)gh + GENL_HDRLEN, len - GENL_HDRLEN);
	if (!tb[NL80211_ATTR_BSS])
		return;
	parse(b, NL80211_BSS_MAX, ATTR_DATA(tb[NL80211_ATTR_BSS]), ATTR_LEN(tb[NL80211_ATTR_BSS]));
	nbss++;
	if (b[NL80211_BSS_BSSID]) {
		uint8_t *m = ATTR_DATA(b[NL80211_BSS_BSSID]);
		printf("%02x:%02x:%02x:%02x:%02x:%02x", m[0], m[1], m[2], m[3], m[4], m[5]);
	}
	if (b[NL80211_BSS_FREQUENCY])
		printf(" %4u MHz", u32(b[NL80211_BSS_FREQUENCY]));
	if (b[NL80211_BSS_SIGNAL_MBM])
		printf(" %6.2f dBm", (int32_t)u32(b[NL80211_BSS_SIGNAL_MBM]) / 100.0);
	if (b[NL80211_BSS_SEEN_MS_AGO])
		printf(" age %u ms", u32(b[NL80211_BSS_SEEN_MS_AGO]));
	if (b[NL80211_BSS_LAST_SEEN_BOOTTIME]) {
		struct timespec ts;
		clock_gettime(CLOCK_BOOTTIME, &ts);
		uint64_t seen = *(uint64_t *)ATTR_DATA(b[NL80211_BSS_LAST_SEEN_BOOTTIME]);
		uint64_t now = (uint64_t)ts.tv_sec * 1000000000ull + ts.tv_nsec;
		printf(" seen_boottime %.3f s (now %.3f, %+.3f s)", seen / 1e9, now / 1e9,
		       ((double)seen - (double)now) / 1e9);
	} else {
		printf(" no-seen-boottime");
	}
	if (b[NL80211_BSS_TSF])
		printf(" tsf %llu", (unsigned long long)*(uint64_t *)ATTR_DATA(b[NL80211_BSS_TSF]));
	if (b[NL80211_BSS_STATUS])
		printf(" status %u", u32(b[NL80211_BSS_STATUS]));
	printf(" ies=%d beacon_ies=%d prresp=%d ",
	       b[NL80211_BSS_INFORMATION_ELEMENTS] ? ATTR_LEN(b[NL80211_BSS_INFORMATION_ELEMENTS]) : -1,
	       b[NL80211_BSS_BEACON_IES] ? ATTR_LEN(b[NL80211_BSS_BEACON_IES]) : -1,
	       b[NL80211_BSS_PRESP_DATA] ? 1 : 0);
	if (b[NL80211_BSS_INFORMATION_ELEMENTS])
		print_ssid(ATTR_DATA(b[NL80211_BSS_INFORMATION_ELEMENTS]),
			   ATTR_LEN(b[NL80211_BSS_INFORMATION_ELEMENTS]));
	if (b[NL80211_BSS_BEACON_IES]) {
		printf(" beacon:");
		print_ssid(ATTR_DATA(b[NL80211_BSS_BEACON_IES]), ATTR_LEN(b[NL80211_BSS_BEACON_IES]));
	}
	putchar('\n');
}

/* ---- channels ---- */
static void chans_cb(struct genlmsghdr *gh, int len)
{
	struct nlattr *tb[NL80211_ATTR_MAX + 1];

	parse(tb, NL80211_ATTR_MAX, (char *)gh + GENL_HDRLEN, len - GENL_HDRLEN);
	if (tb[NL80211_ATTR_WIPHY_NAME])
		printf("wiphy %s\n", (char *)ATTR_DATA(tb[NL80211_ATTR_WIPHY_NAME]));
	if (!tb[NL80211_ATTR_WIPHY_BANDS])
		return;
	struct nlattr *band = ATTR_DATA(tb[NL80211_ATTR_WIPHY_BANDS]);
	int blen = ATTR_LEN(tb[NL80211_ATTR_WIPHY_BANDS]);
	for (; ATTR_OK(band, blen); band = ATTR_NEXT(band, blen)) {
		struct nlattr *bt[NL80211_BAND_ATTR_MAX + 1];
		parse(bt, NL80211_BAND_ATTR_MAX, ATTR_DATA(band), ATTR_LEN(band));
		if (!bt[NL80211_BAND_ATTR_FREQS])
			continue;
		printf(" band %d:", ATTR_TYPE(band));
		struct nlattr *f = ATTR_DATA(bt[NL80211_BAND_ATTR_FREQS]);
		int flen = ATTR_LEN(bt[NL80211_BAND_ATTR_FREQS]);
		for (; ATTR_OK(f, flen); f = ATTR_NEXT(f, flen)) {
			struct nlattr *ft[NL80211_FREQUENCY_ATTR_MAX + 1];
			parse(ft, NL80211_FREQUENCY_ATTR_MAX, ATTR_DATA(f), ATTR_LEN(f));
			if (!ft[NL80211_FREQUENCY_ATTR_FREQ])
				continue;
			printf(" %u", u32(ft[NL80211_FREQUENCY_ATTR_FREQ]));
			if (ft[NL80211_FREQUENCY_ATTR_DISABLED]) printf("[off]");
			if (ft[NL80211_FREQUENCY_ATTR_NO_IR]) printf("[no-ir]");
			if (ft[NL80211_FREQUENCY_ATTR_RADAR]) printf("[radar]");
			if (ft[NL80211_FREQUENCY_ATTR_MAX_TX_POWER])
				printf("(%u)", u32(ft[NL80211_FREQUENCY_ATTR_MAX_TX_POWER]) / 100);
		}
		putchar('\n');
	}
}

/* ---- regulatory ---- */
static void reg_cb(struct genlmsghdr *gh, int len)
{
	struct nlattr *tb[NL80211_ATTR_MAX + 1];

	parse(tb, NL80211_ATTR_MAX, (char *)gh + GENL_HDRLEN, len - GENL_HDRLEN);
	printf("reg %s", tb[NL80211_ATTR_REG_ALPHA2] ? (char *)ATTR_DATA(tb[NL80211_ATTR_REG_ALPHA2]) : "?");
	if (tb[NL80211_ATTR_WIPHY])
		printf(" (wiphy %u, self-managed=%d)", u32(tb[NL80211_ATTR_WIPHY]),
		       !!tb[NL80211_ATTR_WIPHY_SELF_MANAGED_REG]);
	putchar('\n');
	if (!tb[NL80211_ATTR_REG_RULES])
		return;
	struct nlattr *r = ATTR_DATA(tb[NL80211_ATTR_REG_RULES]);
	int rlen = ATTR_LEN(tb[NL80211_ATTR_REG_RULES]);
	for (; ATTR_OK(r, rlen); r = ATTR_NEXT(r, rlen)) {
		struct nlattr *rt[NL80211_REG_RULE_ATTR_MAX + 1];
		parse(rt, NL80211_REG_RULE_ATTR_MAX, ATTR_DATA(r), ATTR_LEN(r));
		printf("  %u-%u kHz bw %u flags 0x%x eirp %u\n",
		       rt[NL80211_ATTR_FREQ_RANGE_START] ? u32(rt[NL80211_ATTR_FREQ_RANGE_START]) : 0,
		       rt[NL80211_ATTR_FREQ_RANGE_END] ? u32(rt[NL80211_ATTR_FREQ_RANGE_END]) : 0,
		       rt[NL80211_ATTR_FREQ_RANGE_MAX_BW] ? u32(rt[NL80211_ATTR_FREQ_RANGE_MAX_BW]) : 0,
		       rt[NL80211_ATTR_REG_RULE_FLAGS] ? u32(rt[NL80211_ATTR_REG_RULE_FLAGS]) : 0,
		       rt[NL80211_ATTR_POWER_RULE_MAX_EIRP] ? u32(rt[NL80211_ATTR_POWER_RULE_MAX_EIRP]) : 0);
	}
}

int main(int argc, char **argv)
{
	const char *what = argc > 1 ? argv[1] : "scan";
	struct sockaddr_nl sa = { .nl_family = AF_NETLINK };
	int one = 1;

	sk = socket(AF_NETLINK, SOCK_RAW | SOCK_CLOEXEC, NETLINK_GENERIC);
	if (sk < 0 || bind(sk, (void *)&sa, sizeof(sa)) < 0) {
		perror("netlink");
		return 1;
	}
	setsockopt(sk, SOL_NETLINK, NETLINK_EXT_ACK, &one, sizeof(one));
	send_genl(GENL_ID_CTRL, CTRL_CMD_GETFAMILY, 0, CTRL_ATTR_FAMILY_NAME, "nl80211", 8);
	recv_all(family_cb);
	if (!family_id) {
		fprintf(stderr, "no nl80211\n");
		return 1;
	}

	if (!strcmp(what, "scan")) {
		uint32_t idx = if_nametoindex(argc > 2 ? argv[2] : "wlan0");
		if (!idx) {
			perror("if_nametoindex");
			return 1;
		}
		send_genl(family_id, NL80211_CMD_GET_SCAN, NLM_F_DUMP, NL80211_ATTR_IFINDEX, &idx, 4);
		int r = recv_all(scan_cb);
		printf("%d BSS (dump %d)\n", nbss, r);
	} else if (!strcmp(what, "chans")) {
		/* split dumps carry the bands in pieces; ask for the split format */
		char flag = 0;
		(void)flag;
		send_genl(family_id, NL80211_CMD_GET_WIPHY, NLM_F_DUMP, NL80211_ATTR_SPLIT_WIPHY_DUMP, NULL, 0);
		recv_all(chans_cb);
	} else if (!strcmp(what, "reg")) {
		send_genl(family_id, NL80211_CMD_GET_REG, NLM_F_DUMP, 0, NULL, 0);
		recv_all(reg_cb);
	} else {
		fprintf(stderr, "usage: nlscan scan [if] | chans | reg\n");
		return 2;
	}
	return 0;
}
