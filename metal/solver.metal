#include <metal_stdlib>
using namespace metal;

constant float2 bounds(1.6f,1.0f);
constant float restDensity = 1000;
constant float soundSpeed = 40;
constant float shockViscosity = 0.03;
constant float restitution = 0.05;
constant float latticeNormalization = 1.0137760599860612;

// Wendland C2, normalized in 2D with compact support h = 2.5 spacings.
float weight(float r2,float h) {
    float q = max(0.f,1-sqrt(r2)/h);
    return 7/(M_PI_F*h*h)*q*q*q*q*(5-4*q);
}
float gradientFactor(float r2,float h) {
    float q = max(0.f,1-sqrt(r2)/h);
    return -140/(M_PI_F*h*h*h*h)*q*q*q;
}

kernel void insertParticles(device const float4 *p [[buffer(0)]],
                            device atomic_int *heads [[buffer(1)]],
                            device int *links [[buffer(2)]],
                            constant uint2 &dims [[buffer(3)]],
                            constant float &spacing [[buffer(4)]],
                            uint i [[thread_position_in_grid]]) {
    uint2 cell = min(uint2(max(p[i].xy,0.f)/(2.5f*spacing)),dims-1);
    links[i] = atomic_exchange_explicit(heads+cell.y*dims.x+cell.x,int(i),memory_order_relaxed);
}

constant bool integrate [[function_constant(0)]];
kernel void solve(device const float4 *p [[buffer(0)]],
                  device const int *heads [[buffer(1)]],
                  device const int *links [[buffer(2)]],
                  constant uint2 &dims [[buffer(3)]],
                  constant float &spacing [[buffer(4)]],
                  device float2 *state [[buffer(5)]],
                  device float4 *out [[buffer(6)]],
                  constant float &timeStep [[buffer(7)]],
                  constant float2 &gravity [[buffer(8)]],
                  device atomic_uint *maximumSpeed [[buffer(9)]],
                  constant float &viscosity [[buffer(10)]],
                  uint i [[thread_position_in_grid]]) {
    float h = 2.5f*spacing,h2 = h*h;
    float mass = restDensity*spacing*spacing/latticeNormalization;
    float2 pos = p[i].xy,vel = p[i].zw,acceleration = gravity;
    int2 cell = clamp(int2(pos/h),int2(0),int2(dims)-1);
    bool reflectX = pos.x<h || pos.x>bounds.x-h;
    bool reflectY = pos.y<h || pos.y>bounds.y-h;
    float density = 0;
    for (int cy=max(0,cell.y-1); cy<=min(int(dims.y)-1,cell.y+1); ++cy) {
        for (int cx=max(0,cell.x-1); cx<=min(int(dims.x)-1,cell.x+1); ++cx) {
            for (int j=heads[cy*dims.x+cx]; j>=0; j=links[j]) {
                float2 original = pos-p[j].xy;
                if (dot(original,original)>=h2) continue;
                // Mirror only near a wall. Corner samples reflect both axes.
                for (int y=0; y<=(reflectY ? 1 : 0); ++y) {
                    for (int x=0; x<=(reflectX ? 1 : 0); ++x) {
                        float2 samplePos = p[j].xy,sampleVel = p[j].zw;
                        if (x) {
                            samplePos.x = pos.x<h ? -samplePos.x : 2*bounds.x-samplePos.x;
                            sampleVel.x = -sampleVel.x;
                        }
                        if (y) {
                            samplePos.y = pos.y<h ? -samplePos.y : 2*bounds.y-samplePos.y;
                            sampleVel.y = -sampleVel.y;
                        }
                        float2 d = pos-samplePos;
                        float r2 = dot(d,d);
                        if (r2>=h2) continue;
                        if (!integrate) {
                            density += mass*weight(r2,h);
                        } else if (r2>1e-16f*h2) {
                            float2 a = state[i],b = state[j];
                            float pj = b.y;
                            if (x || y) pj = max(0.f,pj+b.x*dot(gravity,samplePos-p[j].xy));
                            float gradient = gradientFactor(r2,h);
                            float approach = dot(vel-sampleVel,d);
                            float artificial = approach<0 ? -shockViscosity*soundSpeed*h*approach/
                                ((0.5f*(a.x+b.x))*(r2+0.01f*h2)) : 0;
                            float pair = -mass*(a.y/(a.x*a.x)+pj/(b.x*b.x)+artificial);
                            float diffusion = -4*viscosity*mass*r2*gradient/((a.x+b.x)*(r2+0.01f*h2));
                            acceleration += pair*gradient*d+diffusion*(sampleVel-vel);
                        }
                    }
                }
            }
        }
    }
    if (!integrate) {
        state[i] = float2(density,soundSpeed*soundSpeed*max(0.f,density-restDensity));
        return;
    }
    vel += timeStep*acceleration;
    pos += timeStep*vel;
    float radius = 0.5f*spacing;
    for (int k=0; k<2; ++k) {
        if (pos[k]<radius) {
            pos[k] = radius+restitution*(radius-pos[k]);
            if (vel[k]<0) vel[k] *= -restitution;
        } else if (pos[k]>bounds[k]-radius) {
            pos[k] = bounds[k]-radius-restitution*(pos[k]-(bounds[k]-radius));
            if (vel[k]>0) vel[k] *= -restitution;
        }
    }
    out[i] = float4(clamp(pos,float2(radius),bounds-radius),vel);
    atomic_fetch_max_explicit(maximumSpeed,as_type<uint>(length(vel)),memory_order_relaxed);
}
