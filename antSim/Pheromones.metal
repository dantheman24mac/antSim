#include <metal_stdlib>
using namespace metal;

kernel void evaporateVectors(device float* nestX,
                             device float* nestY,
                             device float* foodX,
                             device float* foodY,
                             constant uint& count,
                             constant float& scale,
                             uint gid [[thread_position_in_grid]])
{
    if (gid >= count) return;

    nestX[gid] *= scale;
    nestY[gid] *= scale;
    foodX[gid] *= scale;
    foodY[gid] *= scale;
}

kernel void emitNestSignal(device float* nestX,
                           device float* nestY,
                           constant uint* ringIdx,
                           constant float2* ringDirs,
                           constant uint& ringCount,
                           constant float& strength,
                           constant float& maxMagnitude,
                           uint gid [[thread_position_in_grid]])
{
    if (gid >= ringCount) return;

    uint idx = ringIdx[gid];
    float2 dir = ringDirs[gid] * strength;

    float x = nestX[idx] + dir.x;
    float y = nestY[idx] + dir.y;

    float mag = sqrt(x*x + y*y);
    if (mag > maxMagnitude && mag > 0.0f) {
        float scale = maxMagnitude / mag;
        x *= scale;
        y *= scale;
    }

    nestX[idx] = x;
    nestY[idx] = y;
}
