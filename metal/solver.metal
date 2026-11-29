#include <metal_stdlib>
using namespace metal;

// Particle layout is (x, y, vx, vy). A cell head of -1 ends a linked list.
kernel void insertParticles(device const float4 *p [[buffer(0)]],
                            device atomic_int *heads [[buffer(1)]],
                            device int *links [[buffer(2)]],
                            constant uint2 &dims [[buffer(3)]],
                            constant float &spacing [[buffer(4)]],
                            uint i [[thread_position_in_grid]]) {
    uint2 cell = min(uint2(p[i].xy / (2*spacing)), dims-1);
    links[i] = atomic_exchange_explicit(heads + cell.y*dims.x + cell.x,
                                        int(i), memory_order_relaxed);
}

constant bool integrate [[function_constant(0)]];
kernel void solve(device const float4 *p [[buffer(0)]],
                  device const int *heads [[buffer(1)]],
                  device const int *links [[buffer(2)]],
                  constant uint2 &dims [[buffer(3)]],
                  constant float &spacing [[buffer(4)]],
                  device float2 *state [[buffer(5)]],
                  device float4 *out [[buffer(6)]],
                  uint i [[thread_position_in_grid]]) {
    float h = 2*spacing, h2 = h*h, mass = 1000*spacing*spacing;
    float2 pos = p[i].xy, vel = p[i].zw, acceleration(0,-9.81);
    int2 cell = min(int2(pos/h), int2(dims)-1);
    float density = 0;
    for (int y=max(0,cell.y-1); y<=min(int(dims.y)-1,cell.y+1); ++y) {
        for (int x=max(0,cell.x-1); x<=min(int(dims.x)-1,cell.x+1); ++x) {
            for (int j=heads[y*dims.x+x]; j>=0; j=links[j]) {
                float2 d = pos-p[j].xy;
                float r2 = dot(d,d);
                if (r2 >= h2) continue;
                if (!integrate) {
                    float q = 1-r2/h2;
                    density += mass*(4/(M_PI_F*h2))*q*q*q;
                } else if (r2 > 0) {
                    float r = sqrt(r2), q = 1-r/h;
                    float gradient = (-30/(M_PI_F*h*h2))*q*q/r;
                    float2 a = state[i], b = state[j];
                    float pair = -mass*(a.y/(a.x*a.x)+b.y/(b.x*b.x));
                    float diffusion = -0.04f*mass*r2*gradient/(b.x*(r2+0.01f*h2));
                    acceleration += pair*gradient*d + diffusion*(p[j].zw-vel);
                }
            }
        }
    }
    if (!integrate) {
        state[i] = float2(density,40*max(0.f,density-1000));
        return;
    }
    vel += 0.001f*acceleration;
    pos += 0.001f*vel;
    float2 bounds(1.6f,1);
    vel = select(vel,-0.4f*vel,(pos<0)|(pos>bounds));
    out[i] = float4(clamp(pos,0.f,bounds),vel);
}
