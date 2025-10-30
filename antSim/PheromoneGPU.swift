import Foundation
import Metal
import simd

final class PheromoneGPU {
    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private let evaporationPSO: MTLComputePipelineState?
    private let nestSignalPSO: MTLComputePipelineState?
    
    var isAvailable: Bool {
        device != nil && queue != nil && evaporationPSO != nil && nestSignalPSO != nil
    }
    
    init() {
        let device = MTLCreateSystemDefaultDevice()
        self.device = device
        self.queue = device?.makeCommandQueue()
        guard let device = device,
              let library = device.makeDefaultLibrary() else {
            evaporationPSO = nil
            nestSignalPSO = nil
            return
        }
        evaporationPSO = try? device.makeComputePipelineState(function: library.makeFunction(name: "evaporateVectors")!)
        nestSignalPSO = try? device.makeComputePipelineState(function: library.makeFunction(name: "emitNestSignal")!)
    }
    
    func evaporate(nestX: inout [Float], nestY: inout [Float], foodX: inout [Float], foodY: inout [Float], scale: Float) {
        guard isAvailable else { return }
        guard nestX.count == nestY.count,
              nestX.count == foodX.count,
              nestX.count == foodY.count,
              nestX.count > 0 else {
            return
        }
        guard let device = device,
              let queue = queue,
              let evaporationPSO = evaporationPSO,
              let commandBuffer = queue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            return
        }
        
        let count = nestX.count
        
        let nestXSize = nestX.count * MemoryLayout<Float>.stride
        let nestYSize = nestY.count * MemoryLayout<Float>.stride
        let foodXSize = foodX.count * MemoryLayout<Float>.stride
        let foodYSize = foodY.count * MemoryLayout<Float>.stride
        
        guard let nestXBuffer = device.makeBuffer(length: nestXSize, options: .storageModeShared),
              let nestYBuffer = device.makeBuffer(length: nestYSize, options: .storageModeShared),
              let foodXBuffer = device.makeBuffer(length: foodXSize, options: .storageModeShared),
              let foodYBuffer = device.makeBuffer(length: foodYSize, options: .storageModeShared) else {
            return
        }
        
        // Copy data into buffers
        nestX.withUnsafeBytes { memcpy(nestXBuffer.contents(), $0.baseAddress!, nestXSize) }
        nestY.withUnsafeBytes { memcpy(nestYBuffer.contents(), $0.baseAddress!, nestYSize) }
        foodX.withUnsafeBytes { memcpy(foodXBuffer.contents(), $0.baseAddress!, foodXSize) }
        foodY.withUnsafeBytes { memcpy(foodYBuffer.contents(), $0.baseAddress!, foodYSize) }
        
        encoder.setComputePipelineState(evaporationPSO)
        encoder.setBuffer(nestXBuffer, offset: 0, index: 0)
        encoder.setBuffer(nestYBuffer, offset: 0, index: 1)
        encoder.setBuffer(foodXBuffer, offset: 0, index: 2)
        encoder.setBuffer(foodYBuffer, offset: 0, index: 3)
        var s = scale
        encoder.setBytes(&s, length: MemoryLayout<Float>.stride, index: 4)
        
        let threadsPerThreadgroup = MTLSize(width: 256, height: 1, depth: 1)
        let threadgroups = MTLSize(width: (count + 255) / 256, height: 1, depth: 1)
        
        encoder.dispatchThreadgroups(threadgroups, threadsPerThreadgroup: threadsPerThreadgroup)
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        
        // Copy data back from buffers
        memcpy(&nestX, nestXBuffer.contents(), nestXSize)
        memcpy(&nestY, nestYBuffer.contents(), nestYSize)
        memcpy(&foodX, foodXBuffer.contents(), foodXSize)
        memcpy(&foodY, foodYBuffer.contents(), foodYSize)
    }
    
    func emitNestSignal(nestX: inout [Float], nestY: inout [Float], ringIdx: [Int], ringDirX: [Float], ringDirY: [Float], strength: Float, maxMagnitude: Float) {
        guard isAvailable else { return }
        let count = nestX.count
        guard nestX.count == nestY.count,
              ringIdx.count == count,
              ringDirX.count == count,
              ringDirY.count == count,
              count > 0 else {
            return
        }
        guard let device = device,
              let queue = queue,
              let nestSignalPSO = nestSignalPSO,
              let commandBuffer = queue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            return
        }
        
        // Prepare indices buffer as UInt32 (clamp negatives to 0)
        var indices = ringIdx.map { $0 < 0 ? UInt32(0) : UInt32($0) }
        let indicesSize = indices.count * MemoryLayout<UInt32>.stride
        
        // Prepare directions buffer as simd_float2
        var dirs = [simd_float2]()
        dirs.reserveCapacity(count)
        for i in 0..<count {
            dirs.append(simd_float2(ringDirX[i], ringDirY[i]))
        }
        let dirsSize = dirs.count * MemoryLayout<simd_float2>.stride
        
        let nestXSize = nestX.count * MemoryLayout<Float>.stride
        let nestYSize = nestY.count * MemoryLayout<Float>.stride
        
        guard let nestXBuffer = device.makeBuffer(length: nestXSize, options: .storageModeShared),
              let nestYBuffer = device.makeBuffer(length: nestYSize, options: .storageModeShared),
              let indicesBuffer = device.makeBuffer(length: indicesSize, options: .storageModeShared),
              let dirsBuffer = device.makeBuffer(length: dirsSize, options: .storageModeShared) else {
            return
        }
        
        // Copy data into buffers
        nestX.withUnsafeBytes { memcpy(nestXBuffer.contents(), $0.baseAddress!, nestXSize) }
        nestY.withUnsafeBytes { memcpy(nestYBuffer.contents(), $0.baseAddress!, nestYSize) }
        indices.withUnsafeBytes { memcpy(indicesBuffer.contents(), $0.baseAddress!, indicesSize) }
        dirs.withUnsafeBytes { memcpy(dirsBuffer.contents(), $0.baseAddress!, dirsSize) }
        
        encoder.setComputePipelineState(nestSignalPSO)
        encoder.setBuffer(nestXBuffer, offset: 0, index: 0)
        encoder.setBuffer(nestYBuffer, offset: 0, index: 1)
        encoder.setBuffer(indicesBuffer, offset: 0, index: 2)
        encoder.setBuffer(dirsBuffer, offset: 0, index: 3)
        
        var strengthVar = strength
        var maxMag = maxMagnitude
        encoder.setBytes(&strengthVar, length: MemoryLayout<Float>.stride, index: 4)
        encoder.setBytes(&maxMag, length: MemoryLayout<Float>.stride, index: 5)
        
        let threadsPerThreadgroup = MTLSize(width: 256, height: 1, depth: 1)
        let threadgroups = MTLSize(width: (count + 255) / 256, height: 1, depth: 1)
        
        encoder.dispatchThreadgroups(threadgroups, threadsPerThreadgroup: threadsPerThreadgroup)
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        
        memcpy(&nestX, nestXBuffer.contents(), nestXSize)
        memcpy(&nestY, nestYBuffer.contents(), nestYSize)
    }
}
