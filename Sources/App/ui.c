#include "bridge.h"
#include <errno.h>
#include <fcntl.h>
#include <sys/socket.h>
#include <unistd.h>
#include <xpc/xpc.h>

// Called off the main thread. The signed system service supplies an anonymous
// socket pair so there is no public socket file or user-selected helper path.
int connect_controller(void) {
    const char *service = "local.vanelet.controller";
    xpc_connection_t connection = xpc_connection_create_mach_service(
        service, NULL, XPC_CONNECTION_MACH_SERVICE_PRIVILEGED);
    if (!connection) return -1;
    int fd = -1;
    xpc_connection_set_event_handler(connection, ^(xpc_object_t event) { (void)event; });
    if (xpc_connection_set_peer_team_identity_requirement(connection, service) == 0) {
        xpc_connection_activate(connection);
        xpc_object_t message = xpc_dictionary_create_empty();
        xpc_dictionary_set_uint64(message, "protocol", 1);
        xpc_object_t reply = xpc_connection_send_message_with_reply_sync(connection, message);
        if (xpc_get_type(reply) == XPC_TYPE_DICTIONARY && xpc_connection_get_euid(connection) == 0)
            fd = xpc_dictionary_dup_fd(reply, "channel");
        xpc_release(reply);
        xpc_release(message);
    } else {
        xpc_connection_activate(connection);
    }
    xpc_connection_cancel(connection);
    xpc_release(connection);
    if (fd < 0) return -1;
    int yes = 1;
    if (fcntl(fd, F_SETFL, O_NONBLOCK) || fcntl(fd, F_SETFD, FD_CLOEXEC) ||
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes))) {
        close(fd);
        return -1;
    }
    return fd;
}

// Answer one challenge per main-loop tick. Never queue future heartbeats.
bool serve_ui(int client, int rpm, char *event) {
    char ping;
    ssize_t n = read(client, &ping, 1);
    if (n < 0 && errno == EAGAIN) return true;
    if (n != 1) return false;
    *event = ping;
    if (ping != '?') rpm = 0;
    return write(client, &rpm, sizeof(rpm)) == sizeof(rpm);
}
