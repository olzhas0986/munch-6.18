/* read-only: print every DRM property of crtcs/planes/connectors, save blobs */
#include <drm/drm.h>
#include <drm/drm_mode.h>
#define P(x) ((__u64)(unsigned long)(x))
static __u8 blob[1 << 20];
int main(int argc, char **argv)
{
	int fd = open(argc > 1 ? argv[1] : "/dev/dri/card0", O_RDWR, 0);
	struct drm_set_client_cap cap = { DRM_CLIENT_CAP_UNIVERSAL_PLANES, 1 };
	static __u32 crtc[32], conn[32], plane[64], ids[512];
	static __u64 vals[512];
	struct drm_mode_card_res res = {0};
	struct drm_mode_get_plane_res pres = {0};
	if (fd < 0) { printf("open failed %d\n", fd); return 1; }
	ioctl(fd, DRM_IOCTL_SET_CLIENT_CAP, &cap);
	cap.capability = DRM_CLIENT_CAP_ATOMIC;
	ioctl(fd, DRM_IOCTL_SET_CLIENT_CAP, &cap);
	ioctl(fd, DRM_IOCTL_MODE_GETRESOURCES, &res);
	res.count_fbs = res.count_encoders = 0;
	res.count_crtcs = res.count_crtcs > 32 ? 32 : res.count_crtcs;
	res.count_connectors = res.count_connectors > 32 ? 32 : res.count_connectors;
	res.crtc_id_ptr = P(crtc); res.connector_id_ptr = P(conn);
	ioctl(fd, DRM_IOCTL_MODE_GETRESOURCES, &res);
	pres.count_planes = 64; pres.plane_id_ptr = P(plane);
	ioctl(fd, DRM_IOCTL_MODE_GETPLANERESOURCES, &pres);
	int total = res.count_crtcs + res.count_connectors + pres.count_planes;
	for (int i = 0; i < total; i++) {
		__u32 id, type; const char *tn;
		if (i < res.count_crtcs) { id = crtc[i]; type = DRM_MODE_OBJECT_CRTC; tn = "crtc"; }
		else if (i < res.count_crtcs + res.count_connectors) { id = conn[i - res.count_crtcs]; type = DRM_MODE_OBJECT_CONNECTOR; tn = "conn"; }
		else { id = plane[i - res.count_crtcs - res.count_connectors]; type = DRM_MODE_OBJECT_PLANE; tn = "plane"; }
		struct drm_mode_obj_get_properties op = { .props_ptr = P(ids), .prop_values_ptr = P(vals), .count_props = 512, .obj_id = id, .obj_type = type };
		if (ioctl(fd, DRM_IOCTL_MODE_OBJ_GETPROPERTIES, &op) < 0) continue;
		for (int j = 0; j < op.count_props && j < 512; j++) {
			struct drm_mode_get_property gp = { .prop_id = ids[j] };
			if (ioctl(fd, DRM_IOCTL_MODE_GETPROPERTY, &gp) < 0) continue;
			if (!(gp.flags & DRM_MODE_PROP_BLOB)) {
				printf("%s %u %s = %llu\n", tn, id, gp.name, (unsigned long long)vals[j]);
				continue;
			}
			struct drm_mode_get_blob b = { .blob_id = vals[j] };
			if (!vals[j]) { printf("%s %u %s = blob none\n", tn, id, gp.name); continue; }
			if (ioctl(fd, DRM_IOCTL_MODE_GETPROPBLOB, &b) < 0 || b.length > sizeof(blob)) continue;
			b.data = P(blob);
			if (ioctl(fd, DRM_IOCTL_MODE_GETPROPBLOB, &b) < 0) continue;
			printf("%s %u %s = blob %u bytes\n", tn, id, gp.name, b.length);
			char path[128];
			snprintf(path, sizeof(path), "/data/local/tmp/drmblob/%s%u_%s", tn, id, gp.name);
			int o = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
			if (o >= 0) { write(o, blob, b.length); close(o); }
		}
	}
	return 0;
}
