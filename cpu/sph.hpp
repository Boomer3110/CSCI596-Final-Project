#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <vector>

namespace sph {
using Vec = std::array<float, 2>;
struct Particle { Vec position{}, velocity{}; };
enum class Search { all_pairs, grid };
constexpr float rest_density = 1000.f;
constexpr float sound_speed = 40.f;
constexpr float default_viscosity = 0.001f;
constexpr float shock_viscosity = 0.03f;
constexpr float restitution = 0.05f;
constexpr float lattice_normalization = 1.0137760599860612f;
constexpr float pi = 3.14159265358979323846f;

// Acoustic CFL bound plus a diffusion bound. The speed budget leaves room for
// impact acceleration; faster externally supplied velocities reduce dt further.
inline float stable_step(float spacing, float maximum_speed = 0, float viscosity = default_viscosity) {
    float h = 2.5f*spacing;
    return std::min({0.0005f, 0.2f*h/(sound_speed+std::max(12.f, maximum_speed+2)),
                     0.125f*h*h/viscosity});
}
inline float kernel(float r2, float h) {
    float q = std::max(0.f, 1-std::sqrt(r2)/h);
    return 7/(pi*h*h)*q*q*q*q*(5-4*q);
}
inline float kernel_gradient(float r2, float h) {
    float q = std::max(0.f, 1-std::sqrt(r2)/h);
    return -140/(pi*h*h*h*h)*q*q*q;
}
constexpr Vec bounds{1.6f, 1.0f};

struct Scene {
    float spacing;
    std::vector<Particle> particles;
    Vec gravity{0,-9.81f};
    float maximum_step = 0.0005f;
    float viscosity = default_viscosity;
};

inline float time_step(const Scene& scene) {
    float speed = 0;
    for (auto p : scene.particles)
        speed = std::max(speed,std::sqrt(p.velocity[0]*p.velocity[0]+p.velocity[1]*p.velocity[1]));
    return std::min(scene.maximum_step,stable_step(scene.spacing,speed,scene.viscosity));
}

// Reflections complete kernel support at each planar wall, including the
// double reflection at a corner. Every contributing image is still within
// the original particle's neighbor radius, so the same spatial grid is valid.
struct Sample { Vec position, velocity; bool ghost; };
template<class Visit> inline void images(const Scene& scene, Vec center, const Particle& p, Visit visit) {
    const float h = 2.5f*scene.spacing;
    const bool reflect_x = center[0]<h || center[0]>bounds[0]-h;
    const bool reflect_y = center[1]<h || center[1]>bounds[1]-h;
    for (int y=0; y<=(reflect_y ? 1 : 0); ++y) {
        for (int x=0; x<=(reflect_x ? 1 : 0); ++x) {
            Sample sample{p.position,p.velocity,x!=0 || y!=0};
            if (x) {
                sample.position[0] = center[0]<h ? -p.position[0] : 2*bounds[0]-p.position[0];
                sample.velocity[0] = -p.velocity[0];
            }
            if (y) {
                sample.position[1] = center[1]<h ? -p.position[1] : 2*bounds[1]-p.position[1];
                sample.velocity[1] = -p.velocity[1];
            }
            Vec d{center[0]-sample.position[0],center[1]-sample.position[1]};
            float r2 = d[0]*d[0]+d[1]*d[1];
            if (r2<h*h) visit(sample,d,r2);
        }
    }
}

// Refine the same water column while keeping the kernel radius at 2.5 spacings.
inline Scene dam_break(int refinement = 1) {
    Scene scene{0.04f / refinement, {}};
    for (int y = 1; y <= 12 * refinement; ++y)
        for (int x = 1; x <= 8 * refinement; ++x)
            scene.particles.push_back({{(x-0.5f) * scene.spacing, (y-0.5f) * scene.spacing}, {}});
    return scene;
}

class Neighbors {
    const Scene& scene;
    const float h;
    int columns, rows;
    std::vector<std::vector<int>> cells;

    int cell(float coordinate, int count) const {
        return std::clamp(static_cast<int>(coordinate / h), 0, count - 1);
    }
public:
    Neighbors(const Scene& s, Search search)
        : scene(s), h(2.5f * s.spacing), columns(std::ceil(bounds[0] / h)),
          rows(std::ceil(bounds[1] / h)) {
        if (search == Search::all_pairs) return;
        cells.resize(columns * rows);
        for (int j = 0; j < static_cast<int>(s.particles.size()); ++j) {
            auto p = s.particles[j].position;
            cells[cell(p[1], rows) * columns + cell(p[0], columns)].push_back(j);
        }
    }

    template<class Visit> void each(int i, Visit visit) const {
        auto p = scene.particles[i].position;
        auto check = [&](int j) {
            auto b = scene.particles[j].position;
            Vec d{p[0] - b[0], p[1] - b[1]};
            float r2 = d[0]*d[0] + d[1]*d[1];
            if (r2 < h*h) visit(j, d, r2);
        };
        if (cells.empty()) {
            for (int j = 0; j < static_cast<int>(scene.particles.size()); ++j) check(j);
            return;
        }
        int cx = cell(p[0], columns), cy = cell(p[1], rows);
        for (int y = std::max(0, cy-1); y <= std::min(rows-1, cy+1); ++y)
            for (int x = std::max(0, cx-1); x <= std::min(columns-1, cx+1); ++x)
                for (int j : cells[y*columns+x]) check(j);
    }
};

// Returns densities before the update. Symmetric pair forces preserve fluid
// momentum. Reflected samples impose an impermeable, free-slip wall; their
// hydrostatic pressure extension supplies support against gravity.
inline std::vector<float> step(Scene& scene, Search search) {
    const auto& particles = scene.particles;
    const int n = static_cast<int>(particles.size());
    const float h = 2.5f*scene.spacing, h2 = h*h;
    const float mass = rest_density*scene.spacing*scene.spacing/lattice_normalization;
    const float dt = time_step(scene);
    Neighbors neighbors(scene,search);
    std::vector<float> rho(n), pressure(n);
    for (int i=0; i<n; ++i) {
        neighbors.each(i,[&](int j,Vec,float) {
            images(scene,particles[i].position,particles[j],[&](Sample,Vec,float r2) {
                rho[i] += mass*kernel(r2,h);
            });
        });
        pressure[i] = sound_speed*sound_speed*std::max(0.f,rho[i]-rest_density);
    }
    auto next = particles;
    for (int i=0; i<n; ++i) {
        Vec acceleration = scene.gravity;
        neighbors.each(i,[&](int j,Vec,float) {
            images(scene,particles[i].position,particles[j],[&](Sample sample,Vec d,float r2) {
                if (r2<=1e-16f*h2) return;
                float pj = pressure[j];
                if (sample.ghost) {
                    float hydrostatic = 0;
                    for (int k=0; k<2; ++k)
                        hydrostatic += scene.gravity[k]*(sample.position[k]-particles[j].position[k]);
                    pj = std::max(0.f,pj+rho[j]*hydrostatic);
                }
                float gradient = kernel_gradient(r2,h);
                float approach = 0;
                for (int k=0; k<2; ++k)
                    approach += (particles[i].velocity[k]-sample.velocity[k])*d[k];
                float artificial = approach<0 ? -shock_viscosity*sound_speed*h*approach/
                    ((0.5f*(rho[i]+rho[j]))*(r2+0.01f*h2)) : 0;
                float pair = -mass*(pressure[i]/(rho[i]*rho[i])+pj/(rho[j]*rho[j])+artificial);
                float diffusion = -4*scene.viscosity*mass*r2*gradient/
                    ((rho[i]+rho[j])*(r2+0.01f*h2));
                for (int k=0; k<2; ++k)
                    acceleration[k] += pair*gradient*d[k]+diffusion*(sample.velocity[k]-particles[i].velocity[k]);
            });
        });
        const float radius = 0.5f*scene.spacing;
        for (int k=0; k<2; ++k) {
            auto& v = next[i].velocity[k];
            auto& x = next[i].position[k];
            v += dt*acceleration[k];
            x += dt*v;
            if (x<radius) {
                x = radius+restitution*(radius-x);
                if (v<0) v *= -restitution;
            } else if (x>bounds[k]-radius) {
                x = bounds[k]-radius-restitution*(x-(bounds[k]-radius));
                if (v>0) v *= -restitution;
            }
            x = std::clamp(x,radius,bounds[k]-radius);
        }
    }
    scene.particles.swap(next);
    return rho;
}
}
