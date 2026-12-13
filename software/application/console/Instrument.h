#ifndef InstrumentHeader
#define InstrumentHeader
#include <stdint.h>
#include "CommandText.h"
int InstrumentInit(void);
const char *InstrumentExecute(char *Line);
extern uint32_t InstrumentCommands;
#endif
