#include <cuda.h>
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>

static int check(CUresult result, const char *operation)
{
    if (result == CUDA_SUCCESS)
        return 0;

    const char *message = NULL;
    cuGetErrorString(result, &message);
    fprintf(stderr, "Strata: %s failed (%d)%s%s\n", operation, (int)result,
            message ? " " : "", message ? message : "");
    return 1;
}

int main(int argc, char **argv)
{
    char *end = NULL;
    errno = 0;
    const long ordinal = argc == 2 ? strtol(argv[1], &end, 10) : -1;
    if (argc != 2 || end == argv[1] || *end || errno || ordinal < 0 || ordinal > INT_MAX) {
        fputs("Strata: --device and --gpu require a nonnegative CUDA device number.\n", stderr);
        return 64;
    }

    CUdevice device;
    int major, minor;
    if (check(cuInit(0), "CUDA initialization") ||
        check(cuDeviceGet(&device, (int)ordinal), "CUDA device selection") ||
        check(cuDeviceComputeCapability(&major, &minor, device), "CUDA architecture query"))
        return 1;

    printf("sm_%d%d\n", major, minor);
    return 0;
}
