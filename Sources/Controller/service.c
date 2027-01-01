#include <dispatch/dispatch.h>
#include <stdatomic.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
#include <xpc/xpc.h>

// Only the signed UI of the logged-in console user can request a session.
// The client supplies neither paths nor commands nor file descriptors.
static dispatch_semaphore_t ready;
static atomic_int channel = -1;

static void accept_message(xpc_connection_t peer, xpc_object_t message) {
    if (xpc_get_type(message) != XPC_TYPE_DICTIONARY) return;
    xpc_object_t reply = xpc_dictionary_create_reply(message);
    if (!reply) return;
    struct stat console;
    int pair[2];
    if (xpc_dictionary_get_uint64(message, "protocol") == 1 &&
        stat("/dev/console", &console) == 0 && console.st_uid != 0 &&
        xpc_connection_get_euid(peer) == console.st_uid &&
        socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0) {
        int idle = -1;
        if (atomic_compare_exchange_strong(&channel, &idle, pair[0])) {
            xpc_dictionary_set_fd(reply, "channel", pair[1]);
            dispatch_semaphore_signal(ready);
        } else {
            close(pair[0]);
        }
        close(pair[1]);
    }
    xpc_connection_send_message(peer, reply);
    xpc_release(reply);
}

bool start_listener(void) {
    ready = dispatch_semaphore_create(0);
    dispatch_queue_t queue = dispatch_queue_create("local.vanelet.requests", DISPATCH_QUEUE_SERIAL);
    xpc_connection_t listener = xpc_connection_create_mach_service(
        "local.vanelet.controller", queue, XPC_CONNECTION_MACH_SERVICE_LISTENER);
    if (!listener) return false;
    xpc_connection_set_event_handler(listener, ^(xpc_object_t event) {
        if (xpc_get_type(event) != XPC_TYPE_CONNECTION) return;
        xpc_connection_t peer = (xpc_connection_t)event;
        xpc_connection_set_target_queue(peer, queue);
        xpc_connection_set_event_handler(peer, ^(xpc_object_t message) {
            accept_message(peer, message);
        });
        if (xpc_connection_set_peer_team_identity_requirement(peer, "local.vanelet.app") != 0)
            xpc_connection_cancel(peer);
        xpc_connection_activate(peer);
    });
    xpc_connection_activate(listener);
    return true;
}

int next_client(void) {
    if (dispatch_semaphore_wait(ready, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC)))
        return -1;
    return atomic_exchange(&channel, -2);
}

void session_done(void) { atomic_store(&channel, -1); }
