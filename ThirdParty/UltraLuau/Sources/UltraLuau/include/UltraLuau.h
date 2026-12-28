#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif
struct CWThemeVM;
struct CWScene;
struct CWScene *cw_scene_create(void);
void cw_scene_free(struct CWScene *);
int cw_scene_add(struct CWScene *, const char *name, const uint8_t *bytes, size_t length);
int cw_scene_start(struct CWScene *, const char *display, const char *layout, const char *palette, int dark);
int cw_scene_start_scaled(struct CWScene *, const char *display, const char *layout, const char *palette,
                          int dark, int speed_max_kmh, int speed_max_mph);
int cw_scene_tick(struct CWScene *, double seconds, double kmh, double charge);
// Local right dial only. A zero maximum keeps the original theme.
int cw_scene_tick_dial(struct CWScene *, double seconds, double kmh, double charge,
                       double maximum, double fraction, double power_fraction);
int cw_scene_tick_instruments(struct CWScene *s, double seconds, double kmh, double charge,
                              double maximum, double fraction, double power_fraction,
                              double range_km, double temperature, double outside);
// Explicit warning reserve and crossed ranges for DigiRing, DigiBand and Modular.
// Values are fractions in [0, 1]; an empty range hides that layer.
int cw_scene_tick_instruments_ranges(struct CWScene *s, double seconds, double kmh, double charge,
                                     double maximum, double fraction, double power_fraction,
                                     double range_km, double temperature, double outside,
                                     double reserve_start, double reserve_end,
                                     double crossed_start, double crossed_end);
const char *cw_scene_error(struct CWScene *);
int cw_scene_draw(struct CWScene *, void *context);
struct CWThemeVM *cw_theme_load(const uint8_t *source, size_t size);
void cw_theme_close(struct CWThemeVM *vm);
int cw_theme_number(struct CWThemeVM *vm, const char *path, double *result);
const char *cw_theme_text(struct CWThemeVM *vm, const char *path);

// Multi-display native script UI session. The asset store is shared by up to
// two isolated display VMs; one owning thread calls every function in turn.
// Message queues and per-display faults are isolated. Outgoing transport
// envelopes are built by the caller from the returned display ID and payload.
struct CWUiSession;
struct CWUiSession *cw_ui_create(void);
void cw_ui_free(struct CWUiSession *);
int cw_ui_add_asset(struct CWUiSession *, const char *name, const uint8_t *bytes, size_t length);
int cw_ui_start_display(struct CWUiSession *, const char *display, const char *layout,
                        const char *palette, int dark, int speed_max_kmh, int speed_max_mph);
int cw_ui_set_connected(struct CWUiSession *, int connected);
int cw_ui_set_display_connected(struct CWUiSession *, const char *display, int connected);
int cw_ui_receive(struct CWUiSession *, const char *display, const uint8_t *bytes, size_t length);
int cw_ui_tick(struct CWUiSession *, double seconds);
int cw_ui_take_outgoing(struct CWUiSession *, const char **display, const uint8_t **bytes,
                        size_t *length, uint64_t *generation);
int cw_ui_display_faulted(struct CWUiSession *, const char *display);
void cw_ui_stop_display(struct CWUiSession *, const char *display);
const char *cw_ui_error(struct CWUiSession *, const char *display);
uint64_t cw_ui_message_generation(struct CWUiSession *, const char *display);
#ifdef __cplusplus
}
#endif
