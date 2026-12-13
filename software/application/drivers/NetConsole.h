#ifndef NetConsoleHeader
#define NetConsoleHeader
#include <stdint.h>
enum {
    NetConsoleBase = 0x40020100u,
    NetConsoleStatus = 0x00u,
    NetConsoleData = 0x04u,
    NetConsoleFlush = 0x08u,
    NetConsoleSequence = 0x0cu
};
int NetConsoleTryWrite(const char *Text, uint32_t Limit);
void NetConsoleWrite(const char *Text);
void NetConsoleAnnounce(void);
#endif
