// Regression coverage for dynamic output presentation planning.
//
// Covers: zero-output startup, 2 -> 1 -> 0 -> 1 -> 2 transitions, fresh
// generations on reconnection, duplicate/reordered events, duplicate records,
// and close-before/after-removal ordering.

#include <stdio.h>
#include <stdlib.h>
#include <vector>

#include "../alice_topology.h"

namespace {

int g_failures = 0;

#define EXPECT(cond)                                                     \
  do {                                                                   \
    if (!(cond)) {                                                       \
      fprintf(stderr, "%s:%d: EXPECT failed: %s\n", __FILE__,       \
                   __LINE__, #cond);                                     \
      ++g_failures;                                                      \
    }                                                                    \
  } while (0)

AlicePresentation secondary(AliceMonitorToken monitor, uint64_t generation) {
  AlicePresentation presentation = {};
  presentation.kind = ALICE_PRESENTATION_SECONDARY;
  presentation.monitor = monitor;
  presentation.generation = generation;
  presentation.valid = true;
  return presentation;
}

struct Harness {
  AliceTopologyState state = {};
  uint64_t next_generation = 1;

  // Plans and applies convergence for the given active monitors. Asserts the
  // post-conditions that matter for every step of a topology sequence.
  void converge(const std::vector<AliceMonitorToken>& monitors) {
    const AliceTopologyPlan plan = alice_topology_plan(
        &state, monitors.data(), monitors.size(), next_generation);
    next_generation = plan.next_generation;
    alice_topology_apply(&state, &plan);
    EXPECT(alice_topology_is_converged(&state, monitors.data(),
                                       monitors.size()));
    if (g_failures == 0) {
      // Every presentation on an active monitor has a unique generation.
      std::vector<uint64_t> generations;
      if (state.implicit.valid) generations.push_back(state.implicit.generation);
      for (size_t i = 0; i < state.secondary_count; ++i) {
        generations.push_back(state.secondaries[i].generation);
      }
      for (size_t i = 0; i < generations.size(); ++i) {
        EXPECT(generations[i] > 0);
        for (size_t j = i + 1; j < generations.size(); ++j) {
          EXPECT(generations[i] != generations[j]);
        }
      }
    }
  }

  size_t presentation_count() const {
    return (state.implicit.valid ? 1 : 0) + state.secondary_count;
  }

  const AlicePresentation* find_secondary(AliceMonitorToken monitor) const {
    for (size_t i = 0; i < state.secondary_count; ++i) {
      if (state.secondaries[i].monitor == monitor) return &state.secondaries[i];
    }
    return nullptr;
  }

  void close_implicit() {
    if (state.implicit.valid) state.implicit.closed = true;
  }

  void close_secondary(AliceMonitorToken monitor) {
    for (size_t i = 0; i < state.secondary_count; ++i) {
      if (state.secondaries[i].monitor == monitor) {
        state.secondaries[i].closed = true;
      }
    }
  }

  void add_duplicate_secondary(AliceMonitorToken monitor) {
    if (state.secondary_count >= ALICE_TOPOLOGY_MAX_MONITORS) return;
    state.secondaries[state.secondary_count++] = secondary(monitor, 999);
  }
};

void test_zero_output_startup() {
  Harness harness;
  harness.converge({});
  EXPECT(harness.presentation_count() == 0);

  harness.converge({100});
  EXPECT(harness.state.implicit.valid);
  EXPECT(harness.state.implicit.monitor == 100);
  EXPECT(harness.state.implicit.generation == 1);
  EXPECT(harness.presentation_count() == 1);
}

void test_two_one_zero_one_two() {
  Harness harness;
  harness.converge({100, 200});
  EXPECT(harness.state.implicit.monitor == 100);
  EXPECT(harness.find_secondary(200) != nullptr);
  EXPECT(harness.presentation_count() == 2);
  const uint64_t implicit_generation = harness.state.implicit.generation;
  const uint64_t secondary_generation =
      harness.find_secondary(200)->generation;

  // 2 -> 1
  harness.converge({100});
  EXPECT(harness.presentation_count() == 1);
  EXPECT(harness.find_secondary(200) == nullptr);
  EXPECT(harness.state.implicit.generation == implicit_generation);

  // 1 -> 0 (implicit host hidden, engine session retained by the runner)
  harness.converge({});
  EXPECT(harness.presentation_count() == 0);
  EXPECT(!harness.state.implicit.valid);

  // 0 -> 1: fresh generation, same implicit presentation
  harness.converge({100});
  EXPECT(harness.state.implicit.valid);
  EXPECT(harness.state.implicit.monitor == 100);
  EXPECT(harness.state.implicit.generation > implicit_generation);

  // 1 -> 2: the returning secondary gets a fresh generation too
  harness.converge({100, 200});
  EXPECT(harness.presentation_count() == 2);
  EXPECT(harness.find_secondary(200) != nullptr);
  EXPECT(harness.find_secondary(200)->generation > secondary_generation);
}

void test_implicit_reassigned_when_monitor_removed() {
  Harness harness;
  harness.converge({100, 200});
  const uint64_t previous = harness.state.implicit.generation;

  // The implicit host's output disappears while another output remains.
  harness.converge({200});
  EXPECT(harness.state.implicit.valid);
  EXPECT(harness.state.implicit.monitor == 200);
  EXPECT(harness.state.implicit.generation > previous);
  EXPECT(harness.presentation_count() == 1);
}

void test_duplicate_monitor_events_do_not_duplicate_bars() {
  Harness harness;
  harness.converge({100, 200});
  harness.converge({100, 200, 100, 200, 100});
  EXPECT(harness.presentation_count() == 2);
  EXPECT(harness.find_secondary(200) != nullptr);

  // Duplicate notification after the topology already converged.
  const size_t before = harness.presentation_count();
  harness.converge({100, 200});
  EXPECT(harness.presentation_count() == before);
}

void test_duplicate_records_are_collapsed() {
  Harness harness;
  harness.converge({100, 200});
  harness.add_duplicate_secondary(200);
  EXPECT(harness.state.secondary_count == 2);
  harness.converge({100, 200});
  EXPECT(harness.state.secondary_count == 1);
  EXPECT(harness.presentation_count() == 2);
}

void test_implicit_and_secondary_on_same_monitor_converge() {
  Harness harness;
  harness.converge({100, 200});
  // Inject a duplicated record for the implicit monitor, as could happen after
  // a reordered close/recreate cycle.
  harness.add_duplicate_secondary(100);
  harness.converge({100, 200});
  EXPECT(harness.state.secondary_count == 1);
  EXPECT(harness.find_secondary(100) == nullptr);
  EXPECT(harness.presentation_count() == 2);
}

void test_closed_implicit_on_active_output_rebinds_fresh() {
  Harness harness;
  harness.converge({100, 200});
  const uint64_t previous = harness.state.implicit.generation;
  harness.close_implicit();
  harness.converge({100, 200});
  EXPECT(harness.state.implicit.valid);
  EXPECT(harness.state.implicit.monitor == 100);
  EXPECT(harness.state.implicit.generation > previous);
  EXPECT(harness.presentation_count() == 2);
}

void test_closed_secondary_on_active_output_recreates() {
  Harness harness;
  harness.converge({100, 200});
  const uint64_t previous = harness.find_secondary(200)->generation;
  harness.close_secondary(200);
  harness.converge({100, 200});
  EXPECT(harness.find_secondary(200) != nullptr);
  EXPECT(harness.find_secondary(200)->generation > previous);
  EXPECT(harness.presentation_count() == 2);
}

void test_close_and_removal_in_either_order() {
  // Removal first, then a close notification for the removed monitor.
  {
    Harness harness;
    harness.converge({100, 200});
    harness.converge({100});  // monitor removed
    harness.close_secondary(200);  // late close for a stale record
    harness.converge({100});
    EXPECT(harness.presentation_count() == 1);
    EXPECT(harness.find_secondary(200) == nullptr);
  }
  // Close first, then removal, then return.
  {
    Harness harness;
    harness.converge({100, 200});
    harness.close_secondary(200);
    harness.converge({100});
    harness.converge({100, 200});
    EXPECT(harness.presentation_count() == 2);
    EXPECT(harness.find_secondary(200) != nullptr);
  }
}

void test_implicit_closed_while_its_output_is_gone() {
  Harness harness;
  harness.converge({100, 200});
  harness.close_implicit();
  harness.converge({200});
  EXPECT(harness.state.implicit.valid);
  EXPECT(harness.state.implicit.monitor == 200);
  EXPECT(harness.presentation_count() == 1);

  // No outputs: the close is absorbed and the host is hidden, not rebound.
  harness.close_implicit();
  harness.converge({});
  EXPECT(harness.presentation_count() == 0);
}

void test_generations_never_reused_across_returning_outputs() {
  Harness harness;
  harness.converge({100});
  std::vector<uint64_t> generations;
  for (int cycle = 0; cycle < 4; ++cycle) {
    generations.push_back(harness.state.implicit.generation);
    harness.converge({});
    harness.converge({100});
  }
  generations.push_back(harness.state.implicit.generation);
  for (size_t i = 0; i < generations.size(); ++i) {
    for (size_t j = i + 1; j < generations.size(); ++j) {
      EXPECT(generations[i] != generations[j]);
    }
  }
}

}  // namespace

int main() {
  test_zero_output_startup();
  test_two_one_zero_one_two();
  test_implicit_reassigned_when_monitor_removed();
  test_duplicate_monitor_events_do_not_duplicate_bars();
  test_duplicate_records_are_collapsed();
  test_implicit_and_secondary_on_same_monitor_converge();
  test_closed_implicit_on_active_output_rebinds_fresh();
  test_closed_secondary_on_active_output_recreates();
  test_close_and_removal_in_either_order();
  test_implicit_closed_while_its_output_is_gone();
  test_generations_never_reused_across_returning_outputs();

  if (g_failures != 0) {
    fprintf(stderr, "%d topology expectation(s) failed\n", g_failures);
    return EXIT_FAILURE;
  }
  printf("alice_topology_test: all expectations passed\n");
  return EXIT_SUCCESS;
}
