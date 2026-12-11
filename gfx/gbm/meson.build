# minigbm (AOSP external/minigbm, msm backend) built with the NDK outside AOSP for munch:
#   gralloc.minigbm_msm.so  - gralloc0 module, read by Mesa through the CrOS gralloc API
#   mapper.minigbm.so       - stable-c IMapper 5
#   android.hardware.graphics.allocator-service.minigbm - AIDL IAllocator V2
# The minigbm branch "munch" drops the HIDL mapper 4.0 / libgralloctypes / libbase C++ use,
# so only C libraries from the phone are linked (see gfx/hwc/meson.build).
project('munch-minigbm', ['c', 'cpp'], default_options : ['c_std=gnu11', 'cpp_std=gnu++20', 'buildtype=release', 'cpp_rtti=false', 'b_ndebug=true'])

top = '@ACK@/gfx'
gbm = top / 'minigbm'
aosp = top / 'aosp'

incs = include_directories(
  gbm,
  top / 'aidl-gen-alloc/include',
  aosp / 'interfaces/common/support/include',
  aosp / 'interfaces/graphics/mapper/stable-c/include',
  aosp / 'interfaces/graphics/mapper/stable-c/implutils/include',
  aosp / 'native/libs/binder/ndk/include_platform',
  aosp / 'native/libs/binder/ndk/include_cpp',
  aosp / 'native/libs/binder/ndk/include_ndk',
  aosp / 'native/libs/nativebase/include',
  aosp / 'native/libs/arect/include',
  aosp / 'native/libs/nativewindow/include',
  aosp / 'core/libcutils/include',
  aosp / 'core/libutils/include',
  aosp / 'core/libsync/include',
  aosp / 'core/libsystem/include',
  aosp / 'libbase/include',
  aosp / 'logging/liblog/include',
  aosp / 'libhardware/include',
  top / 'sysroot/include',
  top / 'sysroot/include/libdrm',
)

# Android.bp: minigbm_defaults with msm_cflags, minus HAS_DMABUF_SYSTEM_HEAP (libdmabufheap is
# C++; reserved regions then come from memfd, minigbm's own second choice).
args = ['-D_GNU_SOURCE=1', '-D_FILE_OFFSET_BITS=64', '-DANDROID', '-DANDROID_API_LEVEL=35',
        '-DDRV_MSM', '-DQCOM_DISABLE_COMPRESSED_NV12',
        '-Wno-unused-parameter', '-Wno-sign-compare', '-Wno-missing-field-initializers']

core = []
foreach f : ['amdgpu.c', 'backend_mock.c', 'drv.c', 'drv_array_helpers.c', 'drv_helpers.c',
             'dumb_driver.c', 'i915.c', 'mediatek.c', 'msm.c', 'rockchip.c', 'vc4.c', 'virtgpu.c',
             'virtgpu_cross_domain.c', 'virtgpu_virgl.c', 'xe.c',
             'cros_gralloc/cros_gralloc_buffer.cc', 'cros_gralloc/cros_gralloc_helpers.cc',
             'cros_gralloc/cros_gralloc_driver.cc']
  core += gbm / f
endforeach
# 32-bit build (cross/android35-armv7a.ini): mediaserver is 32-bit and needs the mapper
suffix = host_machine.cpu_family() == 'arm' ? '32' : ''
devlibs = top / ('devlibs' + suffix)
link = [devlibs / 'libcutils.so', '-llog', devlibs / 'stub/libsync.so',
        top / ('sysroot' + suffix) / 'lib/libdrm.a', '-Wl,--allow-shlib-undefined']

# One driver instance per process, shared by the gralloc0 module and the mapper (as
# libminigbm_gralloc.so in Android.bp): buffers imported through the mapper must be known to
# the gralloc0 perform() calls Mesa makes. Without the platform libc++ (std::__1) there is
# no shared C++ runtime to pass the minigbm C++ API between libraries (the vendor's
# libc++_shared.so is an older NDK one), so both live in mapper.minigbm.so with libc++
# linked in and hidden; gralloc.minigbm_msm.so is a symlink to it, which the Android linker
# loads once (same inode). The allocator is its own process and links the same objects.
libcore = static_library('minigbm_core', core, include_directories : incs,
  c_args : args, cpp_args : args, pic : true)

aidl_utils = gbm / 'cros_gralloc/aidl_utils/CrosGrallocAidlUtils.cc'
aidl_srcs = run_command('find', top / 'aidl-gen-alloc/src', '-name', '*.cpp', check : true).stdout().strip().split('\n')

shared_module('mapper.minigbm',
  [gbm / 'cros_gralloc/mapper_stablec/Mapper.cpp', gbm / 'cros_gralloc/gralloc0/gralloc0.cc',
   aidl_utils] + aidl_srcs,
  name_prefix : '', include_directories : incs, cpp_args : args,
  link_whole : libcore,
  link_args : link + [devlibs / 'stub/libbinder_ndk.so', '-Wl,--exclude-libs,ALL',
               '-Wl,--version-script=' + meson.current_source_dir() / 'mapper.map'])

executable('android.hardware.graphics.allocator-service.minigbm',
  [gbm / 'cros_gralloc/aidl/Allocator.cpp', gbm / 'cros_gralloc/aidl/Main.cpp', aidl_utils,
   aosp / 'interfaces/common/support/NativeHandle.cpp'] + aidl_srcs,
  include_directories : incs, cpp_args : args,
  link_with : libcore, link_args : link + [devlibs / 'stub/libbinder_ndk.so'])
