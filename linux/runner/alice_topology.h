#ifndef ALICE_TOPOLOGY_H_
#define ALICE_TOPOLOGY_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Pure presentation-planning model behind bar reconciliation.
//
// The runner maps its native bar records into this state, asks for a plan, and
// executes the returned actions. Keeping the planning free of GTK/Flutter types
// makes the topology rules (zero outputs, duplicates, reordered close/removal
// notifications, generation reuse) directly testable.

// Opaque monitor identity. The GUI runner uses the GdkMonitor pointer value;
// 0 means "no monitor".
typedef int64_t AliceMonitorToken;

typedef enum {
  ALICE_PRESENTATION_IMPLICIT = 0,
  ALICE_PRESENTATION_SECONDARY = 1,
} AlicePresentationKind;

typedef struct {
  AlicePresentationKind kind;
  AliceMonitorToken monitor;  // 0 when unassigned/hidden
  uint64_t generation;        // > 0 when valid
  bool closed;                // compositor requested close; retire it
  bool valid;                 // record exists
} AlicePresentation;

typedef enum {
  // Show/retarget the implicit-view host window on `monitor` with `generation`.
  // Also used to create the session host when it does not exist yet.
  ALICE_TOPOLOGY_BIND_IMPLICIT = 0,
  // Hide the implicit-view host and retire its record.
  ALICE_TOPOLOGY_HIDE_IMPLICIT = 1,
  // Create a disposable secondary presentation on `monitor`.
  ALICE_TOPOLOGY_CREATE_SECONDARY = 2,
  // Retire the secondary presentation currently on `monitor`.
  ALICE_TOPOLOGY_RETIRE_SECONDARY = 3,
} AliceTopologyActionType;

typedef struct {
  AliceTopologyActionType type;
  AliceMonitorToken monitor;
  // Generation assigned by bind/create; for retires this is the generation of
  // the record to remove (0 retires every record on `monitor`).
  uint64_t generation;
} AliceTopologyAction;

#define ALICE_TOPOLOGY_MAX_MONITORS 24
#define ALICE_TOPOLOGY_MAX_ACTIONS 64

typedef struct {
  AlicePresentation implicit;
  AlicePresentation secondaries[ALICE_TOPOLOGY_MAX_MONITORS];
  size_t secondary_count;
} AliceTopologyState;

typedef struct {
  AliceTopologyAction actions[ALICE_TOPOLOGY_MAX_ACTIONS];
  size_t action_count;
  uint64_t next_generation;
} AliceTopologyPlan;

// Plan convergence from `state` (current records) to `monitors` (active outputs,
// deduplicated, deterministic order: primary first).
//
// Rules:
//  - closed or monitor-stale secondaries are retired;
//  - a closed or monitor-stale implicit record is hidden, and rebound to the
//    first uncovered active monitor with a fresh generation;
//  - every active monitor ends up covered by exactly one presentation;
//  - the implicit presentation is preferred for the first monitor;
//  - retires are listed before binds/creates so the engine is started before
//    secondaries are requested.
AliceTopologyPlan alice_topology_plan(const AliceTopologyState* state,
                                      const AliceMonitorToken* monitors,
                                      size_t monitor_count,
                                      uint64_t next_generation);

// Apply a plan to `state` using the same transition rules the runner applies to
// its native records. Intended for tests and for keeping event-sequence
// coverage honest; the runner applies actions directly to its records.
void alice_topology_apply(AliceTopologyState* state,
                          const AliceTopologyPlan* plan);

// Returns true when `state` has at most one presentation per monitor, no
// retired records, and no record on an inactive monitor.
bool alice_topology_is_converged(const AliceTopologyState* state,
                                 const AliceMonitorToken* monitors,
                                 size_t monitor_count);

#ifdef __cplusplus
}
#endif

#endif  // ALICE_TOPOLOGY_H_
