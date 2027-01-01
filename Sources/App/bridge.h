#include "../Hardware/telemetry.h"
#include <stdbool.h>
bool smc_open(void);
void reset_key_formats(void);
double read_key(const char *name);
int connect_controller(void);
bool serve_ui(int client, int rpm, char *event);
