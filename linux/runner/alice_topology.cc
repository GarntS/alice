#include "alice_topology.h"

#include <string.h>

namespace {

bool monitor_list_contains(const AliceMonitorToken* monitors,
                           size_t monitor_count,
                           AliceMonitorToken token) {
  if (token == 0) return false;
  for (size_t i = 0; i < monitor_count; ++i) {
    if (monitors[i] == token) return true;
  }
  return false;
}

// Returns true when the monitor list already contains `token`.
bool seen_monitor(const AliceMonitorToken* monitors,
                  size_t count,
                  AliceMonitorToken token) {
  for (size_t i = 0; i < count; ++i) {
    if (monitors[i] == token) return true;
  }
  return false;
}

void add_action(AliceTopologyPlan* plan,
                AliceTopologyActionType type,
                AliceMonitorToken monitor,
                uint64_t generation) {
  if (plan->action_count >= ALICE_TOPOLOGY_MAX_ACTIONS) return;
  AliceTopologyAction* action = &plan->actions[plan->action_count++];
  action->type = type;
  action->monitor = monitor;
  action->generation = generation;
}

// Retire exactly one secondary record (identified by generation) so duplicate
// records can be collapsed without destroying the surviving presentation.
void add_retire_secondary(AliceTopologyPlan* plan,
                          AliceMonitorToken monitor,
                          uint64_t generation) {
  add_action(plan, ALICE_TOPOLOGY_RETIRE_SECONDARY, monitor, generation);
}

}  // namespace

AliceTopologyPlan alice_topology_plan(const AliceTopologyState* state,
                                      const AliceMonitorToken* monitors,
                                      size_t monitor_count,
                                      uint64_t next_generation) {
  AliceTopologyPlan plan = {};
  plan.next_generation = next_generation == 0 ? 1 : next_generation;
  if (monitor_count > ALICE_TOPOLOGY_MAX_MONITORS) {
    monitor_count = ALICE_TOPOLOGY_MAX_MONITORS;
  }

  // Deduplicate the active monitor list while preserving its deterministic
  // order. The runner already does this, but the planner is defensive because
  // duplicate notifications must never create duplicate bars.
  AliceMonitorToken active[ALICE_TOPOLOGY_MAX_MONITORS];
  size_t active_count = 0;
  for (size_t i = 0; i < monitor_count; ++i) {
    if (monitors[i] == 0 || seen_monitor(active, active_count, monitors[i])) {
      continue;
    }
    active[active_count++] = monitors[i];
  }

  // Classify secondaries. Anything closed or on an inactive monitor is retired
  // first, then duplicates on the same monitor are collapsed to the earliest
  // surviving record.
  bool keep_secondary[ALICE_TOPOLOGY_MAX_MONITORS] = {};
  AliceMonitorToken covered[ALICE_TOPOLOGY_MAX_MONITORS];
  size_t covered_count = 0;

  for (size_t i = 0; i < state->secondary_count; ++i) {
    const AlicePresentation* secondary = &state->secondaries[i];
    if (!secondary->valid || secondary->closed ||
        !monitor_list_contains(active, active_count, secondary->monitor)) {
      add_retire_secondary(&plan, secondary->monitor, secondary->generation);
      continue;
    }
    if (seen_monitor(covered, covered_count, secondary->monitor)) {
      add_retire_secondary(&plan, secondary->monitor, secondary->generation);
      continue;
    }
    keep_secondary[i] = true;
    covered[covered_count++] = secondary->monitor;
  }

  const bool implicit_active =
      state->implicit.valid && !state->implicit.closed &&
      monitor_list_contains(active, active_count, state->implicit.monitor);
  if (state->implicit.valid && !implicit_active) {
    add_action(&plan, ALICE_TOPOLOGY_HIDE_IMPLICIT, 0, 0);
  }

  if (implicit_active) {
    // The implicit presentation wins its monitor over any secondary that
    // claims the same output.
    for (size_t i = 0; i < state->secondary_count; ++i) {
      if (!keep_secondary[i]) continue;
      if (state->secondaries[i].monitor != state->implicit.monitor) continue;
      add_retire_secondary(&plan, state->secondaries[i].monitor,
                           state->secondaries[i].generation);
      keep_secondary[i] = false;
    }
    size_t write = 0;
    for (size_t i = 0; i < covered_count; ++i) {
      if (covered[i] != state->implicit.monitor) covered[write++] = covered[i];
    }
    covered_count = write;
    covered[covered_count++] = state->implicit.monitor;
  } else if (active_count > 0) {
    AliceMonitorToken target = 0;
    for (size_t i = 0; i < active_count; ++i) {
      if (!seen_monitor(covered, covered_count, active[i])) {
        target = active[i];
        break;
      }
    }
    if (target == 0) {
      // Every active monitor is already covered by secondaries: free the first
      // one and let the immortal implicit presentation take it over.
      target = active[0];
      uint64_t target_generation = 0;
      for (size_t i = 0; i < state->secondary_count; ++i) {
        if (keep_secondary[i] && state->secondaries[i].monitor == target) {
          target_generation = state->secondaries[i].generation;
          break;
        }
      }
      add_retire_secondary(&plan, target, target_generation);
      for (size_t i = 0; i < state->secondary_count; ++i) {
        if (keep_secondary[i] && state->secondaries[i].monitor == target) {
          keep_secondary[i] = false;
        }
      }
      size_t write = 0;
      for (size_t i = 0; i < covered_count; ++i) {
        if (covered[i] != target) covered[write++] = covered[i];
      }
      covered_count = write;
    }
    const uint64_t generation = plan.next_generation++;
    add_action(&plan, ALICE_TOPOLOGY_BIND_IMPLICIT, target, generation);
    covered[covered_count++] = target;
  }

  for (size_t i = 0; i < active_count; ++i) {
    if (seen_monitor(covered, covered_count, active[i])) continue;
    const uint64_t generation = plan.next_generation++;
    add_action(&plan, ALICE_TOPOLOGY_CREATE_SECONDARY, active[i], generation);
    covered[covered_count++] = active[i];
  }

  return plan;
}

void alice_topology_apply(AliceTopologyState* state,
                          const AliceTopologyPlan* plan) {
  for (size_t i = 0; i < plan->action_count; ++i) {
    const AliceTopologyAction* action = &plan->actions[i];
    switch (action->type) {
      case ALICE_TOPOLOGY_HIDE_IMPLICIT:
        state->implicit.valid = false;
        state->implicit.monitor = 0;
        state->implicit.closed = false;
        break;
      case ALICE_TOPOLOGY_BIND_IMPLICIT:
        state->implicit.valid = true;
        state->implicit.kind = ALICE_PRESENTATION_IMPLICIT;
        state->implicit.monitor = action->monitor;
        state->implicit.generation = action->generation;
        state->implicit.closed = false;
        break;
      case ALICE_TOPOLOGY_RETIRE_SECONDARY: {
        size_t write = 0;
        for (size_t j = 0; j < state->secondary_count; ++j) {
          const AlicePresentation* secondary = &state->secondaries[j];
          const bool match =
              secondary->monitor == action->monitor &&
              (action->generation == 0 ||
               secondary->generation == action->generation);
          if (match) continue;
          state->secondaries[write++] = state->secondaries[j];
        }
        state->secondary_count = write;
        break;
      }
      case ALICE_TOPOLOGY_CREATE_SECONDARY: {
        // Collapse any stale duplicate the plan did not retire.
        size_t write = 0;
        for (size_t j = 0; j < state->secondary_count; ++j) {
          if (state->secondaries[j].monitor == action->monitor) continue;
          state->secondaries[write++] = state->secondaries[j];
        }
        state->secondary_count = write;
        if (state->secondary_count < ALICE_TOPOLOGY_MAX_MONITORS) {
          AlicePresentation* secondary =
              &state->secondaries[state->secondary_count++];
          memset(secondary, 0, sizeof(*secondary));
          secondary->kind = ALICE_PRESENTATION_SECONDARY;
          secondary->monitor = action->monitor;
          secondary->generation = action->generation;
          secondary->valid = true;
        }
        break;
      }
    }
  }
}

bool alice_topology_is_converged(const AliceTopologyState* state,
                                 const AliceMonitorToken* monitors,
                                 size_t monitor_count) {
  if (state->implicit.valid) {
    if (state->implicit.closed || state->implicit.monitor == 0 ||
        !monitor_list_contains(monitors, monitor_count, state->implicit.monitor)) {
      return false;
    }
  }
  for (size_t i = 0; i < state->secondary_count; ++i) {
    const AlicePresentation* secondary = &state->secondaries[i];
    if (!secondary->valid || secondary->closed || secondary->monitor == 0) {
      return false;
    }
    if (!monitor_list_contains(monitors, monitor_count, secondary->monitor)) {
      return false;
    }
    for (size_t j = i + 1; j < state->secondary_count; ++j) {
      if (state->secondaries[j].valid &&
          state->secondaries[j].monitor == secondary->monitor) {
        return false;
      }
    }
    if (state->implicit.valid &&
        state->implicit.monitor == secondary->monitor) {
      return false;
    }
  }
  // Every active monitor must be covered.
  for (size_t i = 0; i < monitor_count; ++i) {
    if (monitors[i] == 0) continue;
    bool covered = state->implicit.valid &&
                   state->implicit.monitor == monitors[i];
    for (size_t j = 0; j < state->secondary_count && !covered; ++j) {
      covered = state->secondaries[j].valid &&
                state->secondaries[j].monitor == monitors[i];
    }
    if (!covered) return false;
  }
  return true;
}
