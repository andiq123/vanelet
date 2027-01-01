#include <IOKit/IOKitLib.h>
#include <libkern/OSByteOrder.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

// AppleSMC's private 80-byte request/reply layout on arm64.
typedef struct {
    uint32_t key;
    uint8_t reserved[24];
    uint32_t size, type;
    uint8_t attributes, padding[3], result, status, command, alignment;
    uint32_t index;
    uint8_t bytes[32];
} Packet;
_Static_assert(sizeof(Packet) == 80, "Unexpected SMC ABI");

static io_connect_t smc;
static bool query(Packet input, Packet *output) {
    size_t size = sizeof(*output);
    kern_return_t result = IOConnectCallStructMethod(smc, 2, &input, sizeof(input), output, &size);
#ifdef CONTROLLER
    if (input.command == 6 && (result || output->result || size != sizeof(*output))) {
        static uint32_t previous;
        if (input.key != previous)
            fprintf(stderr, "Write %08x: IOKit %x, SMC %02x, size %zu\n",
                    input.key, result, result ? 0 : output->result, size);
        previous = input.key;
    }
#endif
    return result == KERN_SUCCESS && size == sizeof(*output) && !output->result;
}

#if defined(BRIDGE) && !defined(CONTROLLER)
// The main-thread UI reads a fixed set of keys. Cache only the wire format,
// never sensor values. The privileged controller always queries independently.
static struct { uint32_t key, size, type; } formats[32];

void reset_key_formats(void) {
    memset(formats, 0, sizeof(formats));
}
#endif

double read_key(const char *name) {
    Packet request = {.command = 9}, reply = {0};
    for (int i = 0; i < 4; i++) request.key = request.key * 256 + name[i];
#if defined(BRIDGE) && !defined(CONTROLLER)
    size_t i = 0;
    const size_t count = sizeof(formats) / sizeof(formats[0]);
    while (i < count && formats[i].key && formats[i].key != request.key) i++;
    if (i < count && formats[i].key) {
        reply.type = formats[i].type;
        reply.size = formats[i].size;
    } else {
        if (!query(request, &reply)) return NAN;
        if (i < count) {
            formats[i].key = request.key;
            formats[i].size = reply.size;
            formats[i].type = reply.type;
        }
    }
#else
    if (!query(request, &reply)) return NAN;
#endif
    uint32_t type = reply.type;
    request.size = reply.size;
    request.command = 5;
    if (request.size > sizeof(reply.bytes) || !query(request, &reply)) {
#if defined(BRIDGE) && !defined(CONTROLLER)
        reset_key_formats();
#endif
        return NAN;
    }
    if (type == 'flt ' && request.size == 4) {
        float value;
        memcpy(&value, reply.bytes, sizeof(value));
        return value;
    }
    if (type == 'ui8 ' && request.size == 1) return reply.bytes[0];
    if (type == 'ui32' && request.size == 4)
        return OSReadBigInt32(reply.bytes, 0);
    return NAN;
}

bool smc_open(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return false;
    kern_return_t result = IOServiceOpen(service, mach_task_self(), 0, &smc);
    IOObjectRelease(service);
    if (result != KERN_SUCCESS) {
        fprintf(stderr, "AppleSMC open failed: %x\n", result);
        return false;
    }
    return true;
}

#ifndef BRIDGE
static void temperatures(void) {
    double count = read_key("#KEY");
    if (!(count > 0 && count <= 65536)) return;
    for (unsigned i = 0; i < count; i++) {
        Packet reply;
        if (!query((Packet){.command = 8, .index = i}, &reply)) continue;
        char key[5] = {0};
        OSWriteBigInt32(key, 0, reply.key);
        if (key[0] != 'T') continue;
        double temp = read_key(key);
        if (temp > 0 && temp < 130) printf("%.4s  %5.1f °C\n", key, temp);
    }
}

int main(int argc, char **argv) {
    if (argc > 2 || (argc == 2 && strcmp(argv[1], "sensors"))) {
        fprintf(stderr, "Usage: vanelet [sensors]\n");
        return 2;
    }
    if (!smc_open()) return 1;
    double count = read_key("FNum");
    if (!(count >= 0 && count <= 10)) {
        fprintf(stderr, "Fan count unavailable\n");
        IOServiceClose(smc);
        return 1;
    }
    printf("%.0f fans | Ftst %.0f\n", count, read_key("Ftst"));
    for (int i = 0; i < count; i++) {
        char key[] = "F0Ac";
        key[1] += i;
        double actual = read_key(key);
        strcpy(key + 2, "Mn");
        double min = read_key(key);
        strcpy(key + 2, "Mx");
        double max = read_key(key);
        strcpy(key + 2, "Tg");
        double target = read_key(key);
        strcpy(key + 2, "Md");
        double mode = read_key(key);
        printf("Fan %d | %.0f RPM | min %.0f | max %.0f | target %.0f | mode %.0f\n",
               i, actual, min, max, target, mode);
    }
    if (argc == 2) temperatures();
    IOServiceClose(smc);
}
#endif

#ifdef CONTROLLER
#include <sys/sysctl.h>
#include <unistd.h>

bool model_ok(void) {
    char model[64] = {0};
    size_t size = sizeof(model);
    return sysctlbyname("hw.model", model, &size, NULL, 0) == 0 &&
           !strcmp(model, "Mac16,8");
}

bool set_fan_key(const char *key, int value) {
    Packet request = {.command = 9}, reply = {0};
    for (int i = 0; i < 4; i++) request.key = request.key * 256 + key[i];
    if (!query(request, &reply)) return false;
    switch (request.key) {
        case 'Ftst': case 'F0Md': case 'F1Md':
            if (reply.type != 'ui8 ' || reply.size != 1 || (value != 0 && value != 1)) return false;
            request.bytes[0] = value;
            break;
        case 'F0Tg': case 'F1Tg': {
            if (reply.type != 'flt ' || reply.size != 4 || value < 2317 || value > 7826) return false;
            float rpm = value;
            memcpy(request.bytes, &rpm, sizeof(rpm));
            break;
        }
        default: return false;
    }
    request.size = reply.size;
    request.command = 6;
    return query(request, &reply);
}
#endif
#ifdef CONTROLLER
#include <poll.h>
bool pulse_ready(int fd) {
    struct pollfd p = {.fd = fd, .events = POLLIN};
    return poll(&p, 1, 4500) > 0;
}
#endif

#ifdef CONTROLLER
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <IOKit/IOMessage.h>

// Worker thread only. Defer acknowledging sleep until the worker has
// restored the fans. The OS releases the registration if the worker dies.
static io_connect_t power;
static bool sleeping, pending;
static long notification;

static void power_message(void *context, io_service_t service, natural_t type, void *arg) {
    (void)context;
    (void)service;
    if (type == kIOMessageCanSystemSleep) {
        IOAllowPowerChange(power, (long)arg);
    } else if (type == kIOMessageSystemWillSleep) {
        sleeping = pending = true;
        notification = (long)arg;
    } else if (type == kIOMessageSystemHasPoweredOn) {
        sleeping = false;
    }
}

bool watch_power(void) {
    IONotificationPortRef port;
    io_object_t notifier;
    power = IORegisterForSystemPower(NULL, &port, power_message, &notifier);
    if (!power) return false;
    CFRunLoopAddSource(CFRunLoopGetCurrent(), IONotificationPortGetRunLoopSource(port),
                       kCFRunLoopDefaultMode);
    return true;
}

bool sleep_requested(bool restored) {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, false);
    if (restored && pending) {
        IOAllowPowerChange(power, notification);
        pending = false;
    }
    return sleeping || pending;
}
#endif
