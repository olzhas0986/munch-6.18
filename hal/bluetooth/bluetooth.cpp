/*
 * Bluetooth HAL over the HCI user channel of the kernel, in place of QTI's HIDL service: the
 * kernel's hci_qca owns the UART and loads the firmware of the QCA6390 whenever hci0 is
 * opened, this passes the HCI packets between that socket and the Android stack.
 */
#define LOG_TAG "bt.munch"

#include <aidl/android/hardware/bluetooth/BnBluetoothHci.h>
#include <aidl/android/hardware/bluetooth/IBluetoothHciCallbacks.h>
#include <android/binder_manager.h>
#include <android/binder_process.h>
#include <android/log.h>
#include <errno.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>

#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#define ALOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define ALOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

using aidl::android::hardware::bluetooth::BnBluetoothHci;
using aidl::android::hardware::bluetooth::IBluetoothHciCallbacks;
using aidl::android::hardware::bluetooth::Status;

namespace {

/* from the kernel's <net/bluetooth/hci_sock.h> */
constexpr int kAfBluetooth = 31;
constexpr int kBtProtoHci = 1;
struct SockaddrHci {
    sa_family_t family;
    uint16_t dev;
    uint16_t channel;
};
constexpr uint16_t kChannelUser = 1;

constexpr int kHciDevDown = _IOW('H', 202, int);

enum : uint8_t { kCommand = 1, kAcl = 2, kSco = 3, kEvent = 4, kIso = 5 };

int openUserChannel() {
    SockaddrHci addr = {kAfBluetooth, 0, kChannelUser};

    for (int i = 0; i < 30; i++) {
        int fd = socket(kAfBluetooth, SOCK_RAW | SOCK_CLOEXEC, kBtProtoHci);

        if (fd < 0) {
            ALOGE("socket: %s", strerror(errno));
            return -1;
        }
        /* the kernel may have it up from its own setup, before the firmware was there */
        if (ioctl(fd, kHciDevDown, 0) && errno != EALREADY) ALOGI("hci0 down: %s", strerror(errno));
        if (!bind(fd, reinterpret_cast<sockaddr*>(&addr), sizeof(addr))) return fd;
        /* busy while the kernel sets the controller up, or is about to power it off */
        ALOGI("bind hci0: %s", strerror(errno));
        close(fd);
        usleep(200 * 1000);
    }
    return -1;
}

bool readAddress(const char* path, uint8_t* address) {
    static const uint8_t zero[6] = {};
    FILE* f = fopen(path, "re");

    if (!f) return false;
    bool ok = fread(address, 1, 6, f) == 6;
    fclose(f);
    return ok && memcmp(address, zero, 6);
}

/*
 * The controller of the QCA6390 comes up with the same placeholder address in every phone.
 * The vendor's nv_mac leaves zeros when the modem NV has no address, so keep our own file:
 * a copy of what the stock kernel used, or a random one made once. Most significant byte
 * first in both files, as the command takes it.
 */
void setAddress(int fd) {
    uint8_t packet[10] = {kCommand, 0x14, 0xfc, 6}; /* EDL_WRITE_BD_ADDR, 0xfc14 */
    uint8_t* address = packet + 4;
    const char* own = "/data/vendor/bluetooth/bdaddr";

    if (!readAddress("/data/vendor/mac_addr/bt.mac", address) && !readAddress(own, address)) {
        arc4random_buf(address, 6);
        address[0] = 0x22; /* locally administered */
        address[1] = 0x22;
        FILE* f = fopen(own, "we");
        if (f) {
            fwrite(address, 1, 6, f);
            fclose(f);
        }
    }
    if (write(fd, packet, sizeof(packet)) != sizeof(packet)) {
        ALOGE("cannot set the address");
        return;
    }
    /* the answer is for us, not for the stack */
    pollfd p = {fd, POLLIN, 0};
    uint8_t answer[260];
    while (poll(&p, 1, 300) > 0 && ::read(fd, answer, sizeof(answer)) > 0) {
    }
    ALOGI("address set");
}

class BluetoothHci : public BnBluetoothHci {
  public:
    BluetoothHci()
        : mDeath(AIBinder_DeathRecipient_new([](void* cookie) {
              ALOGI("the stack died");
              static_cast<BluetoothHci*>(cookie)->shutdown();
          })) {}

    ndk::ScopedAStatus initialize(const std::shared_ptr<IBluetoothHciCallbacks>& cb) override {
        if (!cb) return ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
        std::lock_guard<std::mutex> lock(mLock);
        if (mFd >= 0) {
            cb->initializationComplete(Status::ALREADY_INITIALIZED);
            return ndk::ScopedAStatus::ok();
        }
        mFd = openUserChannel();
        if (mFd < 0) {
            cb->initializationComplete(Status::UNABLE_TO_OPEN_INTERFACE);
            return ndk::ScopedAStatus::ok();
        }
        setAddress(mFd);
        mStop = eventfd(0, EFD_CLOEXEC);
        mCallbacks = cb;
        AIBinder_linkToDeath(cb->asBinder().get(), mDeath.get(), this);
        mReader = std::thread(&BluetoothHci::read, this, mFd, mStop, cb);
        ALOGI("hci0 open");
        cb->initializationComplete(Status::SUCCESS);
        return ndk::ScopedAStatus::ok();
    }

    ndk::ScopedAStatus close() override {
        shutdown();
        return ndk::ScopedAStatus::ok();
    }

    ndk::ScopedAStatus sendHciCommand(const std::vector<uint8_t>& d) override { return send(kCommand, d); }
    ndk::ScopedAStatus sendAclData(const std::vector<uint8_t>& d) override { return send(kAcl, d); }
    ndk::ScopedAStatus sendScoData(const std::vector<uint8_t>& d) override { return send(kSco, d); }
    ndk::ScopedAStatus sendIsoData(const std::vector<uint8_t>& d) override { return send(kIso, d); }

    void shutdown() {
        std::lock_guard<std::mutex> lock(mLock);
        if (mFd < 0) return;
        AIBinder_unlinkToDeath(mCallbacks->asBinder().get(), mDeath.get(), this);
        uint64_t one = 1;
        write(mStop, &one, sizeof(one));
        mReader.join();
        ::close(mFd);
        ::close(mStop);
        mFd = mStop = -1;
        mCallbacks = nullptr;
        ALOGI("hci0 closed");
    }

  private:
    ndk::ScopedAStatus send(uint8_t type, const std::vector<uint8_t>& data) {
        std::vector<uint8_t> packet;

        packet.reserve(data.size() + 1);
        packet.push_back(type);
        packet.insert(packet.end(), data.begin(), data.end());
        std::lock_guard<std::mutex> lock(mLock);
        if (mFd >= 0 && write(mFd, packet.data(), packet.size()) != static_cast<ssize_t>(packet.size()))
            ALOGE("write type %u: %s", type, strerror(errno));
        return ndk::ScopedAStatus::ok();
    }

    /* one read of the user channel is one packet, the first byte its type */
    void read(int fd, int stop, std::shared_ptr<IBluetoothHciCallbacks> cb) {
        std::vector<uint8_t> buf(1 << 16);
        pollfd fds[2] = {{fd, POLLIN, 0}, {stop, POLLIN, 0}};

        for (;;) {
            if (poll(fds, 2, -1) < 0 && errno != EINTR) break;
            if (fds[1].revents) return;
            if (!(fds[0].revents & (POLLIN | POLLERR | POLLHUP))) continue;
            ssize_t n = ::read(fd, buf.data(), buf.size());
            if (n <= 1) {
                ALOGE("read: %s", n < 0 ? strerror(errno) : "short packet");
                if (n < 0 && errno == EINTR) continue;
                break;
            }
            std::vector<uint8_t> data(buf.begin() + 1, buf.begin() + n);
            switch (buf[0]) {
                case kEvent: cb->hciEventReceived(data); break;
                case kAcl: cb->aclDataReceived(data); break;
                case kSco: cb->scoDataReceived(data); break;
                case kIso: cb->isoDataReceived(data); break;
                default: ALOGE("packet type %u", buf[0]);
            }
        }
        ALOGE("hci0 lost");
        exit(1); /* init starts us again, the stack restarts with us */
    }

    std::mutex mLock;
    int mFd = -1;
    int mStop = -1;
    std::thread mReader;
    std::shared_ptr<IBluetoothHciCallbacks> mCallbacks;
    ndk::ScopedAIBinder_DeathRecipient mDeath;
};

}  // namespace

int main() {
    ABinderProcess_setThreadPoolMaxThreadCount(0);
    auto hci = ndk::SharedRefBase::make<BluetoothHci>();
    const std::string name = std::string(BluetoothHci::descriptor) + "/default";
    binder_status_t status = AServiceManager_addService(hci->asBinder().get(), name.c_str());
    if (status != STATUS_OK) {
        ALOGE("addService %s: %d", name.c_str(), status);
        sleep(10);
        return 1;
    }
    ALOGI("serving %s", name.c_str());
    ABinderProcess_joinThreadPool();
    return 1;
}
