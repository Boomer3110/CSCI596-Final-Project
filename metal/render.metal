#include <metal_stdlib>
using namespace metal;

struct Vertex {
    float4 position [[position]];
    float2 uv;
    float2 velocity;
    float2 world;
};
constant float2 corners[] = {
    float2(-1,-1), float2(1,-1), float2(-1,1),
    float2(-1,1), float2(1,-1), float2(1,1)
};
constant float2 tankSize(1.6, 1.0);
constexpr sampler linearSampler(coord::normalized, address::clamp_to_edge, filter::linear);

vertex Vertex tankVertex(uint id [[vertex_id]]) {
    return { float4(corners[id], 0, 1), corners[id], float2(0), float2(0) };
}

// One physical boundary for the liquid mask, particle mask, and frame. The
// distance is in drawable pixels, so antialiasing stays consistent on resize.
float containerDistance(float2 world, float4 projection) {
    float2 pixelSize = max(fwidth(world),float2(0.000001));
    float2 halfSize = tankSize*0.5/pixelSize;
    float2 position = (world-tankSize*0.5)/pixelSize;
    float radius = 3.0*max(projection.w,1.0);
    float2 q = abs(position)-halfSize+radius;
    return length(max(q,0.0))+min(max(q.x,q.y),0.0)-radius;
}

fragment float4 containerFragment(Vertex v [[stage_in]], constant float4 &params [[buffer(0)]]) {
    float2 world = (v.uv/params.xy*0.5+0.5)*tankSize;
    float d = containerDistance(world,params);
    float width = 3.0*max(params.w,1.0);
    float alpha = smoothstep(-0.75,0.75,d)*(1-smoothstep(width-0.75,width+0.75,d));
    float innerLight = 1-smoothstep(0.0,1.25,abs(d));
    float outerLight = 1-smoothstep(0.0,0.8,abs(d-width));
    float3 color = float3(0.125,0.19,0.255)+innerLight*float3(0.08,0.10,0.12)
                   +outerLight*float3(0.025,0.035,0.045);
    return float4(color,alpha);
}

fragment float4 tankFragment(Vertex v [[stage_in]], constant float4 &params [[buffer(0)]],
                             constant float4 &pointer [[buffer(1)]], texture2d<float> field [[texture(0)]]) {
    float2 uv = v.uv*float2(0.5,-0.5)+0.5;
    float2 world = (v.uv/params.xy*0.5+0.5)*tankSize;
    float boundary = containerDistance(world,params);
    float inside = 1-smoothstep(-0.75,0.75,boundary);
    float3 bg = float3(0.043,0.071,0.106);
    float glow = exp(-length((uv-float2(0.5,0.6))*float2(1,1.5))*3);
    bg += glow*float3(0.006,0.010,0.018);
    float2 grid = abs(fract(world/0.1-0.5)-0.5)/max(fwidth(world/0.1),float2(0.0001));
    float dots = 1-smoothstep(0.4,1.3,length(grid));
    bg += inside*dots*float3(0.025,0.038,0.05);
    if (pointer.x>=0) {
        float dist = length(world-pointer.xy);
        float ring = 1-smoothstep(0.0,max(fwidth(dist)*1.5,0.001),abs(dist-0.16));
        bg += ring*inside*float3(0.03,0.06,0.09);
    }
    if (params.z<0) return float4(bg,1);

    // Optics = density, vertical water depth, advected foam, local speed.
    float4 data = field.sample(linearSampler,uv);
    float coverage = smoothstep(0.58,0.78,data.r)*inside;
    float2 texel = 1.0/float2(field.get_width(),field.get_height());
    float gx = field.sample(linearSampler,uv+float2(texel.x*2,0)).r
             - field.sample(linearSampler,uv-float2(texel.x*2,0)).r;
    float gy = field.sample(linearSampler,uv+float2(0,texel.y*2)).r
             - field.sample(linearSampler,uv-float2(0,texel.y*2)).r;
    float2 normal = normalize(float2(-gx,gy)+float2(0,0.00001));
    float transmission = exp(-data.g*5.0);
    float3 color = mix(float3(0.035,0.23,0.48),float3(0.06,0.49,0.72),transmission);
    // Depth tint replaces the previous bevel/specular treatment. Highlights
    // appear on the upward free surface rather than around every particle.
    color = mix(color,bg*float3(0.4,0.9,1.15),0.13);
    color += float3(0.025,0.055,0.075)*inside*dots*transmission;
    float wallDistance = min(min(world.x,tankSize.x-world.x),min(world.y,tankSize.y-world.y));
    float freeSurface = smoothstep(0.0,params.z*0.65,wallDistance);
    float contour = (1-smoothstep(0.75,1.55,data.r))*smoothstep(0.0,0.65,normal.y)*freeSurface;
    color = mix(color,float3(0.53,0.79,0.89),contour*0.65);
    float fleck = fract(sin(dot(floor(world*850),float2(127.1,311.7)))*43758.5453);
    float foam = data.b*mix(0.38,1.0,smoothstep(0.3,0.7,fleck));
    color = mix(color,float3(0.82,0.91,0.94),clamp(foam*1.6,0.0,0.85));
    return float4(mix(bg,color,coverage),1);
}

vertex Vertex particleVertex(uint id [[vertex_id]], uint particle [[instance_id]],
                             device const float4 *particles [[buffer(0)]],
                             constant float4 &params [[buffer(1)]]) {
    float4 p = particles[particle];
    float2 world = p.xy + corners[id] * params.z;
    return {float4((world/tankSize*2-1)*params.xy,0,1), corners[id], p.zw, world};
}

fragment float4 fieldFragment(Vertex v [[stage_in]]) {
    float q = max(1-dot(v.uv,v.uv),0.0);
    float density = q*q*q;
    return float4(density,density*v.velocity,density*dot(v.velocity,v.velocity));
}

fragment float4 particleFragment(Vertex v [[stage_in]], constant float4 &params [[buffer(0)]]) {
    float r = length(v.uv);
    float alpha = (1-smoothstep(1-fwidth(r),1.0,r))
                 *(1-smoothstep(-0.75,0.75,containerDistance(v.world,params)));
    float3 color = mix(float3(0.06,0.55,0.78),float3(0.64,0.95,0.96),clamp(length(v.velocity)/3,0.0,1.0));
    return float4(color,alpha);
}

// Optional user input, applied only by the interactive demo. Benchmarks and
// numerical reference runs keep the original solver unchanged.
kernel void stirParticles(device float4 *particles [[buffer(0)]],
                          constant float4 &pointer [[buffer(1)]],
                          constant float &timeStep [[buffer(2)]],
                          uint i [[thread_position_in_grid]]) {
    float2 delta = particles[i].xy-pointer.xy;
    float influence = pow(max(1-length(delta)/0.16,0.0),2.0);
    particles[i].zw += (pointer.zw-particles[i].zw)*(1-exp(-35*timeStep*influence));
}

// Smooth the reconstructed density before calculating surface normals. This
// removes the visible particle lattice without reading any simulation data back.
float4 filteredField(texture2d<float, access::sample> input, float2 uv, float2 offset) {
    float4 value = input.sample(linearSampler, uv) * 0.227027;
    const float weights[] = {0.1945946,0.1216216,0.054054,0.016216};
    for (int i=1; i<=4; ++i)
        value += (input.sample(linearSampler,uv+offset*float(i))
                 +input.sample(linearSampler,uv-offset*float(i))) * weights[i-1];
    return value;
}
kernel void smoothHorizontal(texture2d<float,access::sample> input [[texture(0)]],
                             texture2d<float,access::write> output [[texture(1)]],
                             constant float &radius [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    if (id.x>=output.get_width() || id.y>=output.get_height()) return;
    float2 size(input.get_width(),input.get_height());
    output.write(filteredField(input,(float2(id)+0.5)/size,float2(radius/size.x,0)),id);
}
kernel void smoothVertical(texture2d<float,access::sample> input [[texture(0)]],
                           texture2d<float,access::write> output [[texture(1)]],
                           constant float &radius [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    if (id.x>=output.get_width() || id.y>=output.get_height()) return;
    float2 size(input.get_width(),input.get_height());
    output.write(filteredField(input,(float2(id)+0.5)/size,float2(0,radius/size.y)),id);
}


// Display-only optics: depth below each free surface and a small amount of
// velocity/compression-driven foam. Foam is advected and decays in simulation
// time, so pausing freezes its appearance. It never feeds back into SPH.
kernel void waterOptics(texture2d<float,access::sample> fluid [[texture(0)]],
                        texture2d<float,access::sample> previous [[texture(1)]],
                        texture2d<float,access::write> output [[texture(2)]],
                        constant float4 &projection [[buffer(0)]],
                        constant float4 &timing [[buffer(1)]],
                        uint x [[thread_position_in_grid]]) {
    uint width = output.get_width(), height = output.get_height();
    if (x>=width) return;
    float2 size(width,height), texel = 1.0/size;
    float worldDy = 1.0/(float(height)*projection.y);
    float worldDx = 1.6/(float(width)*projection.x);
    float depth = 0;
    for (uint y=0; y<height; ++y) {
        float2 uv = (float2(x,y)+0.5)/size;
        float2 world = (uv-0.5)*float2(1.6,-1.0)/projection.xy+tankSize*0.5;
        if (any(world<0) || any(world>tankSize)) {
            output.write(float4(0),uint2(x,y));
            continue;
        }
        float4 data = fluid.sample(linearSampler,uv);
        // Integrate water along the light ray. Air pockets do not reset
        // absorption and create bright vertical seams through the pool.
        if (data.r>0.65) depth += worldDy;
        float2 velocity = data.gb/max(data.r,0.05);
        float speed = sqrt(max(data.a/max(data.r,0.05),0.0));
        float2 backtrace = uv-velocity*timing.x*float2(projection.x/1.6,-projection.y);
        float foam = timing.y>0.5 ? 0 : previous.sample(linearSampler,backtrace).b;
        float4 left = fluid.sample(linearSampler,uv-float2(texel.x,0));
        float4 right = fluid.sample(linearSampler,uv+float2(texel.x,0));
        float4 above = fluid.sample(linearSampler,uv-float2(0,texel.y));
        float4 below = fluid.sample(linearSampler,uv+float2(0,texel.y));
        float divergence = (right.g/max(right.r,0.05)-left.g/max(left.r,0.05))/(2*worldDx)
                         +(above.b/max(above.r,0.05)-below.b/max(below.r,0.05))/(2*worldDy);
        float compression = smoothstep(4.0,32.0,-divergence);
        float surface = (1-smoothstep(1.4,2.8,data.r))*smoothstep(0.6,1.0,data.r);
        float source = surface*smoothstep(0.8,2.3,speed)*(0.18+0.82*compression);
        foam = clamp(foam*exp(-timing.x*1.4)+source*(1-exp(-timing.x*6)),0.0,1.0);
        foam *= (data.r>0.58 && (depth<0.08 || data.r<1.8)) ? 1.0 : 0.0;
        output.write(float4(data.r,depth,foam,speed),uint2(x,y));
    }
}
