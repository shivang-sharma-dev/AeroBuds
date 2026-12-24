#ifndef BT_MACOS_H
#define BT_MACOS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint64_t addr;
    char *name;
    bool connected;
    uint8_t *uuids;
    size_t uuid_count;
} QBBtDevice;

size_t qb_bt_paired(QBBtDevice **out_devices);
void qb_bt_free_paired(QBBtDevice *devices, size_t count);
void qb_bt_free_bytes(uint8_t *p);
size_t qb_bt_services(uint64_t addr, uint8_t **out);
void qb_bt_bring_up(uint64_t addr);
// The handle belongs to one thread: the one that connects also reads, writes and closes. Only qb_bt_wake may come from
// another thread, and never after or during qb_bt_close (BluetoothTransport holds a lock for that).
void *qb_bt_connect(
    uint64_t addr,
    const uint8_t *vendor_uuids_16be,
    size_t vendor_count,
    const uint8_t *plain_spp_uuid_16be,
    char **out_err
);
int qb_bt_read(void *handle, uint8_t *buf, size_t len, int timeout_ms, char **out_err);
// Makes a waiting (or the next) qb_bt_read return 0 at once.
void qb_bt_wake(void *handle);
int qb_bt_write(void *handle, const uint8_t *data, size_t len, char **out_err);
void qb_bt_close(void *handle);
void qb_bt_free_str(char *s);

#ifdef __cplusplus
}
#endif

#endif
