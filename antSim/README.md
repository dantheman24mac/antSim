# antSim

antSim is an interactive SwiftUI-based ant colony simulation for macOS. It models pheromone-driven foraging behaviour, lets you paint food sources in real time, and uses Metal compute shaders when available to keep large pheromone fields responsive.

## Features
- Directional pheromone trails for both nest-ward and food-ward guidance, with continuous evaporation and reinforcement.
- Interactive brush for painting or erasing food resources, plus nest placement and reset controls.
- Real-time heads-up display with population, delivery, birth, and mortality stats.
- Optional Metal-powered compute kernels for pheromone evaporation and nest signalling, with automatic CPU fallback.
- Modular simulation core (`AntWorld`) exposing configuration knobs for tuning movement, pheromone dynamics, food economics, and population limits.

## Requirements
- macOS 13.0 (Ventura) or later.
- Xcode 15 or newer (project uses SwiftUI, Combine, Metal, and the Swift Testing framework template).
- A Mac with a Metal-capable GPU is recommended but not required; the simulation transparently falls back to CPU work.

## Getting Started
1. Clone or download the repository.
2. Open `antSim.xcodeproj` in Xcode.
3. Select the `antSim` scheme and your preferred run destination (Mac).
4. Press ⌘R to build and launch the simulator window.

The SwiftUI preview in `ContentView.swift` can also be used for rapid UI tweaks.

## Running the Simulation
- The simulation starts automatically on launch and advances at ~60 ticks per second using a Combine-driven timer loop.
- Use the toolbar toggle labelled “Run” to pause/resume the world without closing the window.
- Press “Reset” at any time to clear ants, pheromones, and food while keeping the nest location.

## Controls & Interactions
- **Nest toggle**: enable to place or move the nest by clicking in the field. The first placement also spawns the initial ant population.
- **Brush**: when not placing the nest, click-and-drag to paint food. Use the brush radius and intensity sliders in the HUD to adjust coverage and deposition rate.
- **Layer toggles**: switch ants, food heatmap, and pheromone vectors on or off to focus on specific parts of the simulation.
- **Stats panel**: live counters show total ants, deliveries completed, births triggered by deliveries, and ants that have died of old age.

## Simulation Details
- The world is discretised into a grid defined by `AntWorld.Config.cellSize`. Each ant samples pheromone vectors and food density ahead and to its sides to bias steering.
- Nest-bound ants deposit “to-food” pheromone, while foragers deposit “to-nest” pheromone; both fields are vector-valued and capped by `maxPheromone`.
- Deliveries increment `totalDelivered`; every `foodPerBirth` deliveries spawn additional ants up to `maxAnts`.
- Pheromone evaporation and nest signalling run on Metal compute shaders (`Pheromones.metal`) when a compatible device is available. A CPU loop handles the same work if not.
- Distance fields (`nestDist`, `foodDist`) accumulate estimated trail lengths, helping ants prefer shorter routes.

## Configuration
Key parameters live in `AntWorld.Config` (see `antSim/AntWorld.swift`). Adjust them to explore alternate behaviours:
- Movement: `antSpeed`, `antTurnRate`, sensor distance/angle, and sensing weights.
- Pheromones: evaporation rate, deposit strengths, maximum magnitudes, and nest boost window after a delivery.
- Population: initial ant count, delivery-to-birth ratio, life span range, and overall cap.
- Food interaction: pickup thresholds and per-ant consumption.

Changes are applied on the next run/build; there is no UI for live tuning yet.

## GPU Acceleration
`PheromoneGPU` detects Metal availability at runtime:
- If compute pipeline creation succeeds, evaporation and nest emission run via `evaporateVectors` and `emitNestSignal` kernels.
- When Metal is unavailable (e.g., running on unsupported hardware or via SwiftUI previews), the simulation gracefully falls back to CPU loops.

## Testing
The project includes a placeholder Swift Testing suite in `antSimTests/antSimTests.swift`. To add coverage:
1. Populate the `@Test` functions with assertions using `#expect`.
2. Run tests from Xcode with ⌘U or via `xcodebuild test`.

UI tests are scaffolded under `antSimUITests` if you need automation around the SwiftUI interface.

## Future Ideas
- Add presets for different colony behaviours or obstacle layouts.
- Surface configuration sliders in the UI for live tuning.
- Export/import pheromone and food fields for reproducible scenarios.
- Capture screenshots or recordings for documentation and presentations.

> Tip: consider adding animated GIFs or screenshots of emergent trails to this README once you have representative runs.
