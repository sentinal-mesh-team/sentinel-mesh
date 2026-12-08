#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef int (*initialize_fn)(char *);
typedef int (*shutdown_fn)(void);
typedef int (*get_profile_fn)(char **, char **);
typedef int (*update_name_fn)(char *);
typedef void (*free_string_fn)(char *);
typedef int32_t (*network_init_fn)(void);
typedef int32_t (*network_start_fn)(uint64_t *);
typedef int32_t (*network_stop_fn)(void);
typedef int32_t (*network_poll_fn)(uint64_t *, uint64_t *, int32_t *,
                                   char **, int32_t *, unsigned char **, int32_t *);
typedef int32_t (*network_result_fn)(uint64_t, uint64_t, char *, int32_t);
typedef int32_t (*network_neighbors_fn)(char **);
typedef void (*network_free_fn)(void *);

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
    network_init_fn network_init = (network_init_fn)dlsym(handle, "NetworkInitialize");
    network_start_fn network_start = (network_start_fn)dlsym(handle, "NetworkStart");
    network_stop_fn network_stop = (network_stop_fn)dlsym(handle, "NetworkStop");
    network_poll_fn network_poll = (network_poll_fn)dlsym(handle, "NetworkPollCommand");
    network_result_fn network_result = (network_result_fn)dlsym(handle, "NetworkCommandResult");
    network_neighbors_fn network_neighbors = (network_neighbors_fn)dlsym(handle, "NetworkNeighbors");
    network_free_fn network_free = (network_free_fn)dlsym(handle, "NetworkFree");
    if (initialize == NULL || shutdown == NULL || get_profile == NULL ||
        update_name == NULL || free_string == NULL || network_init == NULL ||
        network_start == NULL || network_stop == NULL || network_poll == NULL ||
        network_result == NULL || network_neighbors == NULL || network_free == NULL) {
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
    if (network_init() != 0) {
        fputs("NetworkInitialize failed\n", stderr);
        return 13;
    }
    uint64_t session = 0, command_session = 0, command_id = 0;
    int32_t kind = 0, connection_len = 0, data_len = 0;
    char *connection = NULL, *neighbors = NULL;
    unsigned char *data = NULL;
    if (network_start(&session) != 0 || session == 0 ||
        network_poll(&command_session, &command_id, &kind,
                     &connection, &connection_len, &data, &data_len) != 0 ||
        kind != 1 || command_session != session || command_id == 0) {
        fputs("Network START command failed\n", stderr);
        return 14;
    }
    network_free(connection);
    network_free(data);
    if (network_result(command_session, command_id, NULL, 0) != 0 ||
        network_neighbors(&neighbors) != 0 || neighbors == NULL ||
        strcmp(neighbors, "[]") != 0) {
        fputs("Network start result or empty neighbors failed\n", stderr);
        return 15;
    }
    network_free(neighbors);
    if (network_stop() != 0 ||
        network_poll(&command_session, &command_id, &kind,
                     &connection, &connection_len, &data, &data_len) != 0 ||
        kind != 2 || command_session != session) {
        fputs("Network STOP command failed\n", stderr);
        return 16;
    }
    network_free(connection);
    network_free(data);
    if (network_result(command_session, command_id, NULL, 0) != 0) {
        fputs("Network STOP result failed\n", stderr);
        return 17;
    }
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
    puts("ARM FFI profile persistence and network lifecycle passed.");
    return 0;
}
