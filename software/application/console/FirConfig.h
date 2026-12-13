#ifndef FirConfigHeader
#define FirConfigHeader
#include <stdint.h>
typedef struct {
    int16_t Coefficients[82];
    uint32_t Written[3];
    uint8_t Segments, Enabled;
} FirChannel;
typedef struct { FirChannel Channels[8]; } FirConfiguration;
extern FirConfiguration ActiveConfiguration, StagedConfiguration;
extern uint32_t ConfigurationVersion;
extern int ConfigurationPending;
extern uint32_t AdcLastError, AdcRecoveries;
uint32_t FirLength(uint32_t Segments);
int FirStopped(void);
int FirStop(void);
int FirApply(const FirConfiguration *Configuration);
int FirDefaults(void);
void FirBegin(void);
int FirSetSegments(uint32_t Channel, uint32_t Segments);
int FirPreset(uint32_t Channel, int Impulse);
int FirSetCoefficients(uint32_t Channel, uint32_t Offset, const int32_t *Values, uint32_t Count);
int FirCommit(void);
int FirClear(uint32_t Mask);
int FirStart(int TestMode);
int FirService(void);
#endif
