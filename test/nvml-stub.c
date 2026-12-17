/*
 * A stand-in for NVIDIA's libnvidia-ml.so.1: one GPU with one fan, for running nvfd on a machine that has neither.
 *
 * The GPU is a directory of small files, so that a test can set the temperature and read what nvfd did, and so that
 * separate nvfd processes (the service, `nvfd 0 100`) share one GPU. It is in /dev/shm because nvfd's unit has
 * ProtectSystem=strict, which leaves little else writable.
 *
 *   /dev/shm/nvml-stub/
 *     temperature   in whole °C. No file: 40.
 *     fan-policy    0: the driver runs the fan. 1: someone set it by hand. No file: 0.
 *     fan-speed     in %, the last speed set.
 *     calls         each call that changed something, one per line.
 *     gpus, fans    how many there are. No file: 1.
 *     init-error, set-error
 *                   the NVML error code to return from nvmlInit_v2, or from nvmlDeviceSetFanSpeed_v2. No file: 0, success.
 *
 * Build: cc -shared -fPIC -Wl,-soname,libnvidia-ml.so.1 -o libnvidia-ml.so.1 nvml-stub.c
 */
#include <stdarg.h>
#include <stdio.h>
#include <sys/stat.h>

#define STATE "/dev/shm/nvml-stub/"

/* NVML's types and error codes, as in NVIDIA's nvml.h. The ABI doesn't change. */
typedef int nvmlReturn_t;
typedef struct { unsigned int index; } *nvmlDevice_t;
typedef struct { unsigned int gpu, memory; } nvmlUtilization_t;
typedef struct { unsigned long long total, free, used; } nvmlMemory_t;
enum { SUCCESS = 0, INVALID_ARGUMENT = 2, NOT_SUPPORTED = 3, NO_PERMISSION = 4, LIB_RM_VERSION_MISMATCH = 18 };

static int get(const char *name, int fallback) {
    char path[256];
    int value = fallback;
    snprintf(path, sizeof(path), STATE "%s", name);
    FILE *f = fopen(path, "r");
    if (f) {
        if (fscanf(f, "%d", &value) != 1)
            value = fallback;
        fclose(f);
    }
    return value;
}

/* Written to a temporary file and renamed, so that a test never reads half a value. */
static void put(const char *name, int value) {
    char path[256], tmp[256];
    mkdir(STATE, 0755);
    snprintf(path, sizeof(path), STATE "%s", name);
    snprintf(tmp, sizeof(tmp), STATE ".%s.tmp", name);
    FILE *f = fopen(tmp, "w");
    if (!f)
        return;
    fprintf(f, "%d\n", value);
    fclose(f);
    rename(tmp, path);
}

static void record(const char *format, ...) {
    mkdir(STATE, 0755);
    FILE *f = fopen(STATE "calls", "a");
    if (!f)
        return;
    va_list args;
    va_start(args, format);
    vfprintf(f, format, args);
    va_end(args);
    fclose(f);
}

nvmlReturn_t nvmlInit_v2(void) { return get("init-error", SUCCESS); }
nvmlReturn_t nvmlShutdown(void) { return SUCCESS; }

const char *nvmlErrorString(nvmlReturn_t result) {
    switch (result) {
    case SUCCESS:                 return "Success";
    case INVALID_ARGUMENT:        return "Invalid Argument";
    case NOT_SUPPORTED:           return "Not Supported";
    case NO_PERMISSION:           return "Insufficient Permissions";
    case LIB_RM_VERSION_MISMATCH: return "Driver/library version mismatch";
    default:                      return "Unknown Error";
    }
}

nvmlReturn_t nvmlDeviceGetCount_v2(unsigned int *count) {
    *count = (unsigned int)get("gpus", 1);
    return SUCCESS;
}

nvmlReturn_t nvmlDeviceGetHandleByIndex_v2(unsigned int index, nvmlDevice_t *device) {
    static struct { unsigned int index; } gpus[8];
    if (index >= (unsigned int)get("gpus", 1) || index >= 8)
        return INVALID_ARGUMENT;
    gpus[index].index = index;
    *device = (nvmlDevice_t)(void *)&gpus[index];
    return SUCCESS;
}

nvmlReturn_t nvmlDeviceGetName(nvmlDevice_t device, char *name, unsigned int length) {
    (void)device;
    snprintf(name, length, "Stand-in GPU");
    return SUCCESS;
}

nvmlReturn_t nvmlDeviceGetTemperature(nvmlDevice_t device, int sensor, unsigned int *temperature) {
    (void)device;
    (void)sensor;
    *temperature = (unsigned int)get("temperature", 40);
    return SUCCESS;
}

/* nvmlTemperatureThresholds_t: 0 shutdown, 1 slowdown, 3 the maximum operating temperature. An RTX A4000's values. */
nvmlReturn_t nvmlDeviceGetTemperatureThreshold(nvmlDevice_t device, int threshold, unsigned int *temperature) {
    (void)device;
    switch (threshold) {
    case 0:  *temperature = 103; return SUCCESS;
    case 1:  *temperature = 100; return SUCCESS;
    case 3:  *temperature = 98;  return SUCCESS;
    default: return NOT_SUPPORTED;
    }
}

nvmlReturn_t nvmlDeviceGetUtilizationRates(nvmlDevice_t device, nvmlUtilization_t *utilization) {
    (void)device;
    utilization->gpu = utilization->memory = 0;
    return SUCCESS;
}

nvmlReturn_t nvmlDeviceGetMemoryInfo(nvmlDevice_t device, nvmlMemory_t *memory) {
    (void)device;
    memory->total = memory->free = memory->used = 0;
    return SUCCESS;
}

nvmlReturn_t nvmlDeviceGetPowerUsage(nvmlDevice_t device, unsigned int *milliwatts) {
    (void)device;
    *milliwatts = 0;
    return SUCCESS;
}

nvmlReturn_t nvmlDeviceGetEnforcedPowerLimit(nvmlDevice_t device, unsigned int *milliwatts) {
    (void)device;
    *milliwatts = 0;
    return SUCCESS;
}

nvmlReturn_t nvmlDeviceSetPersistenceMode(nvmlDevice_t device, int mode) {
    (void)device;
    (void)mode;
    return SUCCESS;
}

nvmlReturn_t nvmlDeviceGetNumFans(nvmlDevice_t device, unsigned int *count) {
    (void)device;
    *count = (unsigned int)get("fans", 1);
    return SUCCESS;
}

nvmlReturn_t nvmlDeviceGetFanSpeed_v2(nvmlDevice_t device, unsigned int fan, unsigned int *speed) {
    (void)device;
    (void)fan;
    *speed = (unsigned int)get("fan-speed", 30);
    return SUCCESS;
}

/* NVIDIA: "This function changes the fan control policy to manual." 30-100 is what an RTX A4000 accepts. */
nvmlReturn_t nvmlDeviceSetFanSpeed_v2(nvmlDevice_t device, unsigned int fan, unsigned int speed) {
    int error = get("set-error", SUCCESS);
    (void)device;
    if (error != SUCCESS)
        return error;
    if (speed < 30 || speed > 100)
        return INVALID_ARGUMENT;
    put("fan-speed", (int)speed);
    put("fan-policy", 1);
    record("set fan %u to %u%%\n", fan, speed);
    return SUCCESS;
}

/* Leaves the policy alone. NVIDIA documents this call as the way back to the driver's control, but it has been reported
 * to leave the fan where it was, so nvfd has to set the policy itself as well. */
nvmlReturn_t nvmlDeviceSetDefaultFanSpeed_v2(nvmlDevice_t device, unsigned int fan) {
    (void)device;
    record("default speed for fan %u\n", fan);
    return SUCCESS;
}

nvmlReturn_t nvmlDeviceSetFanControlPolicy(nvmlDevice_t device, unsigned int fan, unsigned int policy) {
    (void)device;
    put("fan-policy", (int)policy);
    record("policy %u for fan %u\n", policy, fan);
    return SUCCESS;
}
