#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

typedef int (*initialize_fn)(char *);
typedef int (*shutdown_fn)(void);
typedef int (*get_profile_fn)(char **, char **);
typedef int (*update_name_fn)(char *);
typedef void (*free_string_fn)(char *);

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
    get_profile_fn get_profile = (get_profile_fn)dlsym(handle, "GetLocalProfile");
    update_name_fn update_name = (update_name_fn)dlsym(handle, "UpdateLocalName");
    free_string_fn free_string = (free_string_fn)dlsym(handle, "FreeCString");
    if (initialize == NULL || shutdown == NULL || get_profile == NULL ||
        update_name == NULL || free_string == NULL) {
        fputs("FFI symbols missing\n", stderr);
        return 4;
    }
    int result = initialize(argv[2]);
    if (result != 0) {
        fprintf(stderr, "Initialize returned %d\n", result);
        return 5;
    }
    char *id = NULL, *name = NULL;
    result = get_profile(&id, &name);
    if (result != 0 || id == NULL || name == NULL || strlen(id) != 64) {
        fprintf(stderr, "GetLocalProfile returned %d or invalid data\n", result);
        return 7;
    }
    char original_id[65];
    memcpy(original_id, id, sizeof(original_id));
    free_string(id);
    free_string(name);
    result = update_name("Aurora FFI smoke");
    if (result != 0) {
        fprintf(stderr, "UpdateLocalName returned %d\n", result);
        return 8;
    }
    result = get_profile(&id, &name);
    if (result != 0 || id == NULL || name == NULL ||
        strcmp(id, original_id) != 0 || strcmp(name, "Aurora FFI smoke") != 0) {
        fputs("Profile update was not visible\n", stderr);
        return 9;
    }
    free_string(id);
    free_string(name);
    result = shutdown();
    if (result != 0) {
        fprintf(stderr, "Shutdown returned %d\n", result);
        return 6;
    }
    result = initialize(argv[2]);
    if (result != 0) {
        fprintf(stderr, "Reinitialize returned %d\n", result);
        return 10;
    }
    result = get_profile(&id, &name);
    if (result != 0 || id == NULL || name == NULL ||
        strcmp(id, original_id) != 0 || strcmp(name, "Aurora FFI smoke") != 0) {
        fputs("Profile did not persist after reopen\n", stderr);
        return 11;
    }
    free_string(id);
    free_string(name);
    result = shutdown();
    if (result != 0) return 12;
    dlclose(handle);
    puts("ARM FFI profile persistence passed.");
    return 0;
}
