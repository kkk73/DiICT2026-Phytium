#ifndef SelfTestHeader
#define SelfTestHeader
#include <stdint.h>
int TestRam(void);
int TestDma(void);
int TestFir(uint32_t Frames);
extern uint32_t TestFrame, TestChannel;
extern int32_t TestExpected, TestActual;
#endif
