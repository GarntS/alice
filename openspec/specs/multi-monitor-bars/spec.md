# multi-monitor-bars Specification

## Purpose
Provide a consistent Alice bar on every monitor available at startup, with interactions retaining the monitor from which they originated.
## Requirements
### Requirement: A bar is rendered on every startup monitor
When layer-shell support is available, Alice SHALL render one 44 px top bar on every active monitor at startup and SHALL maintain one bar per active monitor as topology changes during the session.

#### Scenario: Multiple monitors are available at startup
- **WHEN** Alice starts with two or more active monitors
- **THEN** it renders one 44 px top bar on each monitor

#### Scenario: Bar content is shared across startup monitors
- **WHEN** Alice renders bars on multiple monitors
- **THEN** each bar presents the same shared Alice bar data and controls

#### Scenario: Monitor added during session
- **WHEN** an additional monitor becomes active
- **THEN** Alice creates exactly one bar on it with current shared data and controls without restarting existing bars or the engine session

#### Scenario: Monitor removed during session
- **WHEN** an active monitor disappears
- **THEN** Alice removes that monitor's bar and retains bars on unaffected monitors

#### Scenario: Repeated topology transitions
- **WHEN** active output count transitions from two to one to zero to one to two
- **THEN** Alice converges to exactly one bar per active output after each transition without duplicate presentations

### Requirement: Panel invocation retains its source bar
Alice SHALL associate a panel invocation with the bar on which its control was clicked.

#### Scenario: A panel control is clicked on a non-primary monitor
- **WHEN** a user clicks a panel-opening control on a bar attached to a non-primary monitor
- **THEN** Alice records that bar as the panel invocation source

### Requirement: Open-state feedback is source-specific
Alice SHALL show an open-panel visual state only on the control in the bar that invoked the currently open panel.

#### Scenario: A panel opens from one of several bars
- **WHEN** a user opens a panel from one bar while multiple bars are visible
- **THEN** Alice highlights the invoking control only on that bar
- **AND** it does not highlight matching controls on other bars

### Requirement: Removed bar identities cannot route interactions
Alice SHALL remove obsolete bar identities from the published bar set and SHALL NOT route requests from removed presentations to another output.

#### Scenario: Delayed request from removed bar
- **WHEN** a panel or anchor request arrives for a bar that has been removed
- **THEN** Alice safely rejects or ignores it without opening UI on another monitor

#### Scenario: Output returns with a fresh presentation
- **WHEN** a removed output returns and receives a new bar presentation
- **THEN** the current bar identity is published and obsolete per-view state does not become active again

