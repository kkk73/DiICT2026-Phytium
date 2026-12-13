#ifndef SdCardHeader
#define SdCardHeader
#include <stdint.h>
/* 0成功；1 SPI等待超时；2卡初始化失败；3读命令/数据令牌错误；4传输CRC错误。 */
int SdInitialise(void);
int SdReadBlock(uint32_t Block, uint8_t *Data);
#endif
