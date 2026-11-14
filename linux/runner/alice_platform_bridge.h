#ifndef ALICE_PLATFORM_BRIDGE_H_
#define ALICE_PLATFORM_BRIDGE_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * alice_notify_panel_show:
 *
 * Called from the showPanel MethodChannel handler after creating/updating the
 * panel GTK window. Pushes a PanelCommand (including view_id) into the Dart
 * StreamSink registered by watch_panel_commands().
 */
void alice_notify_panel_show(uint32_t request_id,
                              const char* panel_id,
                              int64_t view_id,
                              bool include_icon_bytes,
                              double anchor_x,
                              double anchor_y,
                              double width,
                              double height);

/**
 * alice_notify_panel_hide:
 *
 * Pushes a request-scoped hide command; an old popup cannot dismiss a newer one.
 */
void alice_notify_panel_hide(uint32_t request_id, const char* panel_id, int64_t view_id);

/**
 * Replace the retained snapshot of current bar presentations.
 *
 * Each entry is an identity pair: the native Flutter view ID and the monotonic
 * presentation generation. Generations let routing reject requests from a
 * retired presentation even when the view ID is reused (which the immortal
 * implicit view requires). Non-positive generations are dropped.
 */
void alice_set_bar_presentations(const int64_t* view_ids,
                                 const int64_t* generations,
                                 size_t count);

#ifdef __cplusplus
}
#endif

#endif  // ALICE_PLATFORM_BRIDGE_H_
