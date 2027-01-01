#include <stdbool.h>
bool smc_open(void);
double read_key(const char *name);
int connect_controller(void);
bool serve_ui(int client, int rpm, char *event);
