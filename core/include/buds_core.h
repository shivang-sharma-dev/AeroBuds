#ifndef BUDS_CORE_H
#define BUDS_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct QBDriver QBDriver;
typedef struct Sim QBSim;

// Every call that returns char* gives a JSON object to free with qb_str_free (see core/src/ui.rs, `step`).
// One thread owns a driver.
QBDriver *qb_driver_new(void);
void qb_driver_free(QBDriver *drv);
char *qb_driver_connected(QBDriver *drv, uint64_t now_ms, const char *name, const char *settings_json);
char *qb_driver_on_bytes(QBDriver *drv, uint64_t now_ms, uint32_t unix_s, const uint8_t *data, size_t len);
char *qb_driver_command(QBDriver *drv, uint64_t now_ms, const char *cmd_json);
char *qb_driver_tick(QBDriver *drv, uint64_t now_ms);
char *qb_driver_disconnected(QBDriver *drv, uint64_t now_ms);
void qb_str_free(char *s);

void qb_oppo_vendor_uuids(uint8_t *out_32_bytes);
void qb_plain_spp_uuid(uint8_t *out_16_bytes);
bool qb_is_supported(const char *name, const uint8_t *uuids_16be, size_t count);

// Simulated earbuds. qb_sim_write returns the reply bytes as hex (free with qb_str_free).
QBSim *qb_sim_new(void);
char *qb_sim_write(QBSim *sim, const uint8_t *data, size_t len);
void qb_sim_free(QBSim *sim);

#endif
