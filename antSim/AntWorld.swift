import Foundation
import CoreGraphics
import SwiftUI

/// A simple, performant ant simulation world with pheromones, food, and a nest.
@MainActor
final class AntWorld: ObservableObject {
    // MARK: - Public configuration
    struct Config {
        var cellSize: CGFloat = 4                // World grid resolution in points per cell
        var evaporation: Float = 0.01            // Pheromone evaporation per tick
        var diffusion: Float = 0.0               // Not used now, but reserved for future
        var pheromoneDeposit: Float = 0.25       // Amount of pheromone dropped per step when carrying food
        var antSpeed: CGFloat = 1.5              // Points per tick
        var antTurnRate: CGFloat = .pi / 16      // Max radians turned per tick when steering
        var sensorDistance: CGFloat = 10         // Distance ahead to sample pheromone
        var sensorAngle: CGFloat = .pi / 6       // Angle offset for left/right sensors
        var pickupThreshold: Float = 0.25        // Food amount at cell to allow pickup
        var pickupAmountPerAnt: Float = 1        // Amount of food an ant removes when picking up
        var foodPerBirth: Int = 5                // New ant spawns for each N units delivered
        var nestRadius: CGFloat = 16             // Fixed nest radius in points
        var initialAnts: Int = 40                // Start population when nest is placed
        var maxAnts: Int = 2000                  // Safety cap
    }

    @Published private(set) var size: CGSize = .zero
    @Published private(set) var ants: [Ant] = []
    @Published private(set) var totalDelivered: Int = 0
    @Published private(set) var nestCenter: CGPoint? = nil

    var config = Config()

    // MARK: - Grid storage
    private var gridWidth: Int = 0
    private var gridHeight: Int = 0
    private var pheromone: [Float] = []
    private var food: [Float] = []

    // Tracks how many births have already been realized for the delivered total
    private var birthsRealizedForDelivered: Int = 0

    // MARK: - Types
    struct Ant {
        var position: CGPoint
        var angle: CGFloat // radians, 0 = +x
        var carryingFood: Bool = false
    }

    // MARK: - Public API
    func reset() {
        ants.removeAll(keepingCapacity: true)
        totalDelivered = 0
        birthsRealizedForDelivered = 0
        pheromone = Array(repeating: 0, count: gridWidth * gridHeight)
        food = Array(repeating: 0, count: gridWidth * gridHeight)
        // Keep nest position but clear field
    }

    func placeNest(at point: CGPoint) {
        let clamped = clampPointToWorld(point)
        nestCenter = clamped
        if ants.isEmpty {
            spawnAnts(config.initialAnts)
        }
    }

    func paintFood(at point: CGPoint, radius: CGFloat, intensity: Float = 0.5) {
        guard gridWidth > 0, gridHeight > 0 else { return }
        let cellsRadius = max(1, Int(radius / max(config.cellSize, 1)))
        let cellCenter = cellIndex(for: point)
        let cx = cellCenter.x
        let cy = cellCenter.y
        let r2 = cellsRadius * cellsRadius
        for dy in -cellsRadius...cellsRadius {
            for dx in -cellsRadius...cellsRadius {
                let x = cx + dx
                let y = cy + dy
                if x < 0 || y < 0 || x >= gridWidth || y >= gridHeight { continue }
                let d2 = dx*dx + dy*dy
                if d2 <= r2 {
                    let idx = x + y * gridWidth
                    // Add some radial falloff for smoother brush
                    let falloff = 1.0 - Float(d2) / Float(r2 + 1)
                    food[idx] = min(food[idx] + intensity * falloff, 5.0) // cap per cell
                }
            }
        }
    }

    func resizeIfNeeded(to newSize: CGSize) {
        // Only reallocate if size meaningfully changed
        guard newSize.width > 0, newSize.height > 0 else { return }
        if abs(newSize.width - size.width) < 1 && abs(newSize.height - size.height) < 1 { return }
        size = newSize
        gridWidth = max(1, Int(floor(newSize.width / max(config.cellSize, 1))))
        gridHeight = max(1, Int(floor(newSize.height / max(config.cellSize, 1))))
        pheromone = Array(repeating: 0, count: gridWidth * gridHeight)
        food = Array(repeating: 0, count: gridWidth * gridHeight)
        ants = ants.compactMap { ant in
            // Clamp existing ants into the new world
            var a = ant
            a.position = clampPointToWorld(a.position)
            return a
        }
    }

    func step(dt: CGFloat = 1.0) {
        guard gridWidth > 0, gridHeight > 0 else { return }
        evaporatePheromones()
        for i in ants.indices {
            updateAnt(index: i, dt: dt)
        }
        realizeBirthsIfNeeded()
        objectWillChange.send() // Ensure UI updates even on in-place array changes
    }

    // MARK: - Private helpers
    private func spawnAnts(_ count: Int) {
        guard let nestCenter else { return }
        guard ants.count < config.maxAnts else { return }
        let spawnCount = min(count, config.maxAnts - ants.count)
        for _ in 0..<spawnCount {
            let jitter = randomUnitVector() * CGFloat.random(in: 0...config.nestRadius)
            let pos = clampPointToWorld(nestCenter + jitter)
            ants.append(Ant(position: pos, angle: CGFloat.random(in: 0..<(2*CGFloat.pi)), carryingFood: false))
        }
    }

    private func updateAnt(index i: Int, dt: CGFloat) {
        guard ants.indices.contains(i) else { return }
        guard gridWidth > 0, gridHeight > 0 else { return }
        var ant = ants[i]

        if ant.carryingFood {
            // Move toward nest, drop pheromones
            if let nest = nestCenter {
                let toNest = (nest - ant.position)
                let desiredAngle = atan2(toNest.y, toNest.x)
                ant.angle = turnTowards(current: ant.angle, target: desiredAngle, maxDelta: config.antTurnRate)
                depositPheromone(at: ant.position, amount: config.pheromoneDeposit)
                ant.position = moveForward(from: ant.position, angle: ant.angle, speed: config.antSpeed * dt)
                ant.position = clampPointToWorld(ant.position)
                if toNest.length <= config.nestRadius {
                    // Deliver food
                    ant.carryingFood = false
                    totalDelivered += 1
                }
            } else {
                // No nest yet: wander
                ant.angle += CGFloat.random(in: -config.antTurnRate...config.antTurnRate)
                ant.position = moveForward(from: ant.position, angle: ant.angle, speed: config.antSpeed * dt)
                ant.position = clampPointToWorld(ant.position)
            }
        } else {
            // Searching: check for food, otherwise follow pheromone gradient with randomness
            if pickUpFoodIfAvailable(at: ant.position) {
                ant.carryingFood = true
            } else {
                // Sense pheromone ahead-left-right
                let sensed = samplePheromoneDirections(from: ant.position, angle: ant.angle)
                // Bias towards the strongest, but add some exploration
                let turnBias: CGFloat
                if sensed.left > sensed.center && sensed.left > sensed.right {
                    turnBias = config.sensorAngle
                } else if sensed.right > sensed.center && sensed.right > sensed.left {
                    turnBias = -config.sensorAngle
                } else {
                    turnBias = 0
                }
                let randomJitter = CGFloat.random(in: -config.antTurnRate...config.antTurnRate)
                ant.angle = normalizeAngle(ant.angle + turnBias * 0.6 + randomJitter * 0.7)
                ant.position = moveForward(from: ant.position, angle: ant.angle, speed: config.antSpeed * dt)
                ant.position = clampPointToWorld(ant.position)
            }
        }

        // Bounce off borders slightly to keep inside
        ant = bounceIfNeeded(ant)

        ants[i] = ant
    }

    private func realizeBirthsIfNeeded() {
        let birthsShouldHave = totalDelivered / max(config.foodPerBirth, 1)
        let toSpawn = birthsShouldHave - birthsRealizedForDelivered
        if toSpawn > 0 {
            spawnAnts(toSpawn)
            birthsRealizedForDelivered = birthsShouldHave
        }
    }

    private func pickUpFoodIfAvailable(at point: CGPoint) -> Bool {
        let c = cellIndex(for: point)
        guard c.x >= 0 && c.y >= 0 && c.x < gridWidth && c.y < gridHeight else { return false }
        let idx = c.x + c.y * gridWidth
        if food[idx] >= config.pickupThreshold {
            let amount = min(config.pickupAmountPerAnt, food[idx])
            food[idx] -= amount
            return true
        }
        return false
    }

    private func depositPheromone(at point: CGPoint, amount: Float) {
        let c = cellIndex(for: point)
        guard c.x >= 0 && c.y >= 0 && c.x < gridWidth && c.y < gridHeight else { return }
        let idx = c.x + c.y * gridWidth
        pheromone[idx] = min(pheromone[idx] + amount, 10.0)
    }

    private func evaporatePheromones() {
        guard !pheromone.isEmpty else { return }
        let evap = max(0, min(config.evaporation, 1))
        for i in pheromone.indices {
            let p = pheromone[i]
            let np = p * (1 - evap)
            pheromone[i] = (np < 0.0001) ? 0 : np
        }
    }

    private func samplePheromoneDirections(from position: CGPoint, angle: CGFloat) -> (left: Float, center: Float, right: Float) {
        let leftAngle = angle + config.sensorAngle
        let rightAngle = angle - config.sensorAngle
        let centerPoint = position + vector(angle: angle) * config.sensorDistance
        let leftPoint = position + vector(angle: leftAngle) * config.sensorDistance
        let rightPoint = position + vector(angle: rightAngle) * config.sensorDistance
        return (
            left: samplePheromone(at: leftPoint),
            center: samplePheromone(at: centerPoint),
            right: samplePheromone(at: rightPoint)
        )
    }

    private func samplePheromone(at point: CGPoint) -> Float {
        let c = cellIndex(for: point)
        if c.x < 0 || c.y < 0 || c.x >= gridWidth || c.y >= gridHeight { return 0 }
        return pheromone[c.x + c.y * gridWidth]
    }

    // MARK: - Drawing helpers (public read-only accessors)
    func forEachFoodCell(_ body: (_ x: Int, _ y: Int, _ value: Float) -> Void) {
        guard gridWidth > 0 && gridHeight > 0 else { return }
        for y in 0..<gridHeight {
            let row = y * gridWidth
            for x in 0..<gridWidth {
                let v = food[row + x]
                if v > 0 { body(x, y, v) }
            }
        }
    }

    func forEachPheromoneCell(_ body: (_ x: Int, _ y: Int, _ value: Float) -> Void) {
        guard gridWidth > 0 && gridHeight > 0 else { return }
        for y in 0..<gridHeight {
            let row = y * gridWidth
            for x in 0..<gridWidth {
                let v = pheromone[row + x]
                if v > 0 { body(x, y, v) }
            }
        }
    }

    func cellRect(x: Int, y: Int) -> CGRect {
        let s = max(config.cellSize, 1)
        return CGRect(x: CGFloat(x) * s, y: CGFloat(y) * s, width: s, height: s)
    }

    // MARK: - Math utilities
    private func cellIndex(for point: CGPoint) -> (x: Int, y: Int) {
        let s = max(config.cellSize, 1)
        let x = max(0, min(gridWidth - 1, Int(point.x / s)))
        let y = max(0, min(gridHeight - 1, Int(point.y / s)))
        return (x, y)
    }

    private func clampPointToWorld(_ p: CGPoint) -> CGPoint {
        CGPoint(x: max(0, min(size.width - 1, p.x)), y: max(0, min(size.height - 1, p.y)))
    }

    private func moveForward(from: CGPoint, angle: CGFloat, speed: CGFloat) -> CGPoint {
        from + vector(angle: angle) * speed
    }

    private func vector(angle: CGFloat) -> CGPoint {
        CGPoint(x: cos(angle), y: sin(angle))
    }

    private func randomUnitVector() -> CGPoint {
        let a = CGFloat.random(in: 0..<(2*CGFloat.pi))
        return vector(angle: a)
    }

    private func turnTowards(current: CGFloat, target: CGFloat, maxDelta: CGFloat) -> CGFloat {
        let delta = normalizeAngle(target - current)
        let clamped = max(-maxDelta, min(maxDelta, delta))
        return normalizeAngle(current + clamped)
    }

    private func normalizeAngle(_ a: CGFloat) -> CGFloat {
        var angle = a
        while angle <= -.pi { angle += 2 * .pi }
        while angle > .pi { angle -= 2 * .pi }
        return angle
    }

    private func bounceIfNeeded(_ ant: Ant) -> Ant {
        var a = ant
        var bounced = false
        if a.position.x <= 0 { a.position.x = 0; a.angle = .pi - a.angle; bounced = true }
        if a.position.x >= size.width - 1 { a.position.x = size.width - 1; a.angle = .pi - a.angle; bounced = true }
        if a.position.y <= 0 { a.position.y = 0; a.angle = -a.angle; bounced = true }
        if a.position.y >= size.height - 1 { a.position.y = size.height - 1; a.angle = -a.angle; bounced = true }
        if bounced { a.angle = normalizeAngle(a.angle) }
        return a
    }
}

// MARK: - CGPoint vector helpers
fileprivate func +(lhs: CGPoint, rhs: CGPoint) -> CGPoint { CGPoint(x: lhs.x + rhs.x, y: lhs.y + rhs.y) }
fileprivate func -(lhs: CGPoint, rhs: CGPoint) -> CGPoint { CGPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y) }
fileprivate func *(lhs: CGPoint, rhs: CGFloat) -> CGPoint { CGPoint(x: lhs.x * rhs, y: lhs.y * rhs) }
fileprivate extension CGPoint { var length: CGFloat { sqrt(x*x + y*y) } }
