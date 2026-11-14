# application-engine-lifecycle Specification

## Purpose
Keep Alice's session state and services available independently of connected output presentations, including periods with no active monitors.
## Requirements
### Requirement: Session survives absence of outputs
Alice SHALL remain running with the same engine session when all outputs disappear and SHALL resume presentation without application restart when outputs return. Output changes SHALL NOT reinitialize session services or shared application state.

#### Scenario: Last output disappears and returns
- **WHEN** the last active output disappears and an output subsequently becomes active
- **THEN** Alice remains running throughout and renders a bar on the returning output using the existing engine session
- **AND** shared application state and service registrations are retained without duplication

#### Scenario: Startup without outputs
- **WHEN** Alice starts on a supported layer-shell compositor with no active outputs
- **THEN** it remains running without visible bars and renders a bar when an output becomes active

### Requirement: Explicit shutdown ends the session
Alice SHALL terminate its engine session and release session resources on explicit application shutdown regardless of the number of connected outputs.

#### Scenario: Shutdown with no outputs
- **WHEN** explicit application shutdown is requested while no outputs are active
- **THEN** Alice terminates without waiting for an output to return

#### Scenario: Shutdown with multiple outputs
- **WHEN** explicit application shutdown is requested with multiple bars visible
- **THEN** all presentations and session resources are released and the process terminates

