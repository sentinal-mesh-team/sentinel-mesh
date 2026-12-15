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
typedef int32_t (*chat_send_fn)(unsigned char *, int32_t, char *, int32_t, char **);
typedef int32_t (*chat_retry_fn)(unsigned char *, int32_t, unsigned char *, int32_t, char **);
typedef int32_t (*chat_messages_fn)(unsigned char *, int32_t, int64_t, int32_t, char **);
typedef int32_t (*chat_conversations_fn)(int64_t, int32_t, char **);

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
    chat_send_fn chat_send = (chat_send_fn)dlsym(handle, "ChatSend");
    chat_retry_fn chat_retry = (chat_retry_fn)dlsym(handle, "ChatRetry");
    chat_messages_fn chat_messages = (chat_messages_fn)dlsym(handle, "ChatMessages");
    chat_conversations_fn chat_conversations = (chat_conversations_fn)dlsym(handle, "ChatConversations");
    if (initialize == NULL || shutdown == NULL || get_profile == NULL ||
        update_name == NULL || free_string == NULL || network_init == NULL ||
        network_start == NULL || network_stop == NULL || network_poll == NULL ||
        network_result == NULL || network_neighbors == NULL || network_free == NULL ||
        chat_send == NULL || chat_retry == NULL || chat_messages == NULL ||
        chat_conversations == NULL) {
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
    /* Chat ABI: argument validation, storage without the radio, history. */
    unsigned char local_peer[32];
    for (int i = 0; i < 32; i++) {
        unsigned int byte = 0;
        sscanf(original_id + 2 * i, "%2x", &byte);
        local_peer[i] = (unsigned char)byte;
    }
    unsigned char other_peer[32] = {0};
    other_peer[0] = 0x42;
    int self_is_other = memcmp(local_peer, other_peer, 32) == 0;
    if (self_is_other) {
        /* The random local NodeID starts with 0x42: pick another peer. */
        other_peer[0] = 0x43;
    }
    if (chat_send(NULL, 32, NULL, 0, NULL) != -1 ||
        chat_send(other_peer, 31, "x", 1, NULL) != -1 ||
        chat_messages(other_peer, 32, -1, 50, NULL) != -1 ||
        chat_conversations(0, 0, NULL) != -1) {
        fputs("Chat ABI accepted invalid arguments\n", stderr);
        return 18;
    }
    char *chat_json = NULL;
    if (chat_send(other_peer, 32, "smoke", 5, &chat_json) != 0 ||
        chat_json == NULL) {
        fputs("ChatSend storage failed\n", stderr);
        return 19;
    }
    network_free(chat_json);
    /* Sending to the own NodeID is rejected without storing. */
    if (chat_send(local_peer, 32, "self", 4, &chat_json) != -3) {
        fputs("ChatSend accepted self delivery\n", stderr);
        return 20;
    }
    chat_json = NULL;
    if (chat_messages(other_peer, 32, 0, 50, &chat_json) != 0 ||
        chat_json == NULL || strstr(chat_json, "smoke") == NULL) {
        fputs("ChatMessages lost the stored message\n", stderr);
        return 21;
    }
    network_free(chat_json);
    chat_json = NULL;
    if (chat_conversations(0, 50, &chat_json) != 0 || chat_json == NULL ||
        strstr(chat_json, "conversations") == NULL) {
        fputs("ChatConversations failed\n", stderr);
        return 22;
    }
    network_free(chat_json);
    unsigned char unknown_message[16] = {0};
    if (chat_retry(other_peer, 32, unknown_message, 16, &chat_json) != -1) {
        fputs("ChatRetry accepted a zero message ID\n", stderr);
        return 23;
    }
    unknown_message[0] = 0xAB;
    if (chat_retry(other_peer, 32, unknown_message, 16, &chat_json) != -7) {
        fputs("ChatRetry accepted an unknown message\n", stderr);
        return 24;
    }
    result = shutdown();
    if (result != 0) return 12;
    dlclose(handle);
    puts("ARM FFI profile persistence, chat storage and network lifecycle passed.");
    return 0;
}
