#include <dlfcn.h>
#include <stdio.h>

typedef int (*initialize_fn)(char *);
typedef int (*shutdown_fn)(void);

int main(int argc, char **argv) {
    if (argc != 3) {
        fputs("usage: smoke LIBRARY DATABASE\n", stderr);
        return 2;
    }
    void *handle = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (handle == NULL) {
        fprintf(stderr, "dlopen: %s\n", dlerror());
        return 3;
    }
    initialize_fn initialize = (initialize_fn)dlsym(handle, "Initialize");
    shutdown_fn shutdown = (shutdown_fn)dlsym(handle, "Shutdown");
    if (initialize == NULL || shutdown == NULL) {
        fputs("FFI symbols missing\n", stderr);
        return 4;
    }
    int result = initialize(argv[2]);
    if (result != 0) {
        fprintf(stderr, "Initialize returned %d\n", result);
        return 5;
    }
    result = shutdown();
    if (result != 0) {
        fprintf(stderr, "Shutdown returned %d\n", result);
        return 6;
    }
    dlclose(handle);
    puts("ARM FFI calls passed.");
    return 0;
}
