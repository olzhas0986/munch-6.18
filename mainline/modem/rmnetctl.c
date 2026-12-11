// SPDX-License-Identifier: GPL-2.0
/*
 * rmnetctl: the rmnet links of the kernel (upstream rmnet), for Android whose ip
 * cannot make them nor show their mux id and flags.
 *
 *   rmnetctl add PARENT NAME MUX [FLAGS]   new link, FLAGS in hex (default 1: deaggregation)
 *   rmnetctl flags NAME MUX FLAGS          change the flags of a link (the kernel wants its mux id)
 *   rmnetctl show [NAME]                   mux id and flags of the rmnet links
 *
 * Upstream flags: 1 ingress deaggregation, 2 MAP commands, 4 ingress MAPv4
 * checksum, 8 egress MAPv4 checksum, 0x10 ingress MAPv5 checksum, 0x20 egress MAPv5.
 */
#include <errno.h>
#include <net/if.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <linux/if_link.h>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <sys/socket.h>

static char buf[65536];

static struct rtattr *put(struct nlmsghdr *n, int type, const void *d, int len)
{
	struct rtattr *a = (void *)((char *)n + NLMSG_ALIGN(n->nlmsg_len));

	a->rta_type = type;
	a->rta_len = RTA_LENGTH(len);
	if (len)
		memcpy(RTA_DATA(a), d, len);
	n->nlmsg_len = NLMSG_ALIGN(n->nlmsg_len) + RTA_ALIGN(a->rta_len);
	return a;
}

static void end(struct nlmsghdr *n, struct rtattr *a)
{
	a->rta_len = (char *)n + n->nlmsg_len - (char *)a;
}

static int talk(int fd, struct nlmsghdr *n)
{
	struct sockaddr_nl sa = { .nl_family = AF_NETLINK };
	struct nlmsghdr *r;
	int len;

	if (sendto(fd, n, n->nlmsg_len, 0, (void *)&sa, sizeof(sa)) < 0)
		return -errno;
	len = recv(fd, buf, sizeof(buf), 0);
	if (len < 0)
		return -errno;
	r = (void *)buf;
	if (r->nlmsg_type == NLMSG_ERROR)
		return ((struct nlmsgerr *)NLMSG_DATA(r))->error;
	return 0;
}

static int link_msg(int fd, int cmd, int flags, const char *parent, const char *name,
		    int mux, long rflags)
{
	char m[1024] = { 0 };
	struct nlmsghdr *n = (void *)m;
	struct ifinfomsg *ifi;
	struct rtattr *li, *data;
	struct ifla_rmnet_flags f = { .flags = rflags, .mask = ~0u };
	unsigned int link;
	unsigned short id = mux;

	n->nlmsg_len = NLMSG_LENGTH(sizeof(*ifi));
	n->nlmsg_type = cmd;
	n->nlmsg_flags = NLM_F_REQUEST | NLM_F_ACK | flags;
	ifi = NLMSG_DATA(n);
	ifi->ifi_family = AF_UNSPEC;
	if (cmd == RTM_NEWLINK && !(flags & NLM_F_CREATE)) {
		ifi->ifi_index = if_nametoindex(name);
		if (!ifi->ifi_index)
			return -ENODEV;
	} else {
		link = if_nametoindex(parent);
		if (!link)
			return -ENODEV;
		put(n, IFLA_LINK, &link, 4);
		put(n, IFLA_IFNAME, name, strlen(name) + 1);
	}
	li = put(n, IFLA_LINKINFO, NULL, 0);
	put(n, IFLA_INFO_KIND, "rmnet", 5);
	data = put(n, IFLA_INFO_DATA, NULL, 0);
	put(n, IFLA_RMNET_MUX_ID, &id, 2);
	if (rflags >= 0)
		put(n, IFLA_RMNET_FLAGS, &f, sizeof(f));
	end(n, data);
	end(n, li);
	return talk(fd, n);
}

static int show(int fd, const char *only)
{
	char m[64] = { 0 };
	struct nlmsghdr *n = (void *)m;
	struct sockaddr_nl sa = { .nl_family = AF_NETLINK };

	n->nlmsg_len = NLMSG_LENGTH(sizeof(struct ifinfomsg));
	n->nlmsg_type = RTM_GETLINK;
	n->nlmsg_flags = NLM_F_REQUEST | NLM_F_DUMP;
	((struct ifinfomsg *)NLMSG_DATA(n))->ifi_family = AF_UNSPEC;
	if (sendto(fd, n, n->nlmsg_len, 0, (void *)&sa, sizeof(sa)) < 0)
		return -errno;
	for (;;) {
		int len = recv(fd, buf, sizeof(buf), 0);

		if (len <= 0)
			return len ? -errno : 0;
		for (struct nlmsghdr *h = (void *)buf; NLMSG_OK(h, len); h = NLMSG_NEXT(h, len)) {
			struct ifinfomsg *ifi = NLMSG_DATA(h);
			int al = IFLA_PAYLOAD(h);
			const char *name = "?";
			int link = 0, mux = -1, kind = 0;
			unsigned int fl = 0;

			if (h->nlmsg_type == NLMSG_DONE)
				return 0;
			if (h->nlmsg_type != RTM_NEWLINK)
				continue;
			for (struct rtattr *a = IFLA_RTA(ifi); RTA_OK(a, al); a = RTA_NEXT(a, al)) {
				if (a->rta_type == IFLA_IFNAME)
					name = RTA_DATA(a);
				else if (a->rta_type == IFLA_LINK)
					link = *(int *)RTA_DATA(a);
				else if (a->rta_type == IFLA_LINKINFO) {
					int il = RTA_PAYLOAD(a);

					for (struct rtattr *b = RTA_DATA(a); RTA_OK(b, il); b = RTA_NEXT(b, il)) {
						if (b->rta_type == IFLA_INFO_KIND)
							kind = !strcmp(RTA_DATA(b), "rmnet");
						if (b->rta_type != IFLA_INFO_DATA)
							continue;
						int dl = RTA_PAYLOAD(b);

						for (struct rtattr *c = RTA_DATA(b); RTA_OK(c, dl); c = RTA_NEXT(c, dl)) {
							if (c->rta_type == IFLA_RMNET_MUX_ID)
								mux = *(unsigned short *)RTA_DATA(c);
							if (c->rta_type == IFLA_RMNET_FLAGS)
								fl = ((struct ifla_rmnet_flags *)RTA_DATA(c))->flags;
						}
					}
				}
			}
			if (!kind || (only && strcmp(only, name)))
				continue;
			char pn[IF_NAMESIZE] = "?";

			if_indextoname(link, pn);
			printf("%s@%s mux %d flags 0x%x\n", name, pn, mux, fl);
		}
	}
}

int main(int argc, char **argv)
{
	int fd = socket(AF_NETLINK, SOCK_RAW | SOCK_CLOEXEC, NETLINK_ROUTE), r = -EINVAL;

	if (fd < 0) {
		perror("netlink");
		return 1;
	}
	if (argc >= 5 && !strcmp(argv[1], "add"))
		r = link_msg(fd, RTM_NEWLINK, NLM_F_CREATE | NLM_F_EXCL, argv[2], argv[3],
			     atoi(argv[4]), argc > 5 ? strtol(argv[5], NULL, 16) : 1);
	else if (argc == 5 && !strcmp(argv[1], "flags"))
		r = link_msg(fd, RTM_NEWLINK, 0, NULL, argv[2], atoi(argv[3]), strtol(argv[4], NULL, 16));
	else if (argc >= 2 && !strcmp(argv[1], "show"))
		r = show(fd, argc > 2 ? argv[2] : NULL);
	else {
		fprintf(stderr, "usage: rmnetctl add PARENT NAME MUX [FLAGS] | flags NAME MUX FLAGS | show [NAME]\n");
		return 2;
	}
	if (r < 0) {
		fprintf(stderr, "rmnetctl %s: %s\n", argv[1], strerror(-r));
		return 1;
	}
	return 0;
}
