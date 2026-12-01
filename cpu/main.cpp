#include "sph.hpp"
#include <chrono>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>

using namespace sph;

void verify() {
    auto a = dam_break();
    a.particles.push_back({{0.079f, 0.079f}, {}});
    a.particles.push_back({{0.081f, 0.081f}, {}});
    auto b = a;
    for (int t = 0; t < 20; ++t) {
        Neighbors reference(a, Search::all_pairs), grid(a, Search::grid);
        for (int i = 0; i < static_cast<int>(a.particles.size()); ++i) {
            std::vector<int> expected, actual;
            reference.each(i, [&](int j, Vec, float){ expected.push_back(j); });
            grid.each(i, [&](int j, Vec, float){ actual.push_back(j); });
            std::sort(actual.begin(), actual.end());
            if (actual != expected) throw std::runtime_error("Neighbor mismatch");
        }
        auto da = step(a, Search::all_pairs), db = step(b, Search::grid);
        auto close = [](float x, float y) {
            if (!(std::abs(x-y) <= 0.0001f * std::max(1.f, std::abs(x))))
                throw std::runtime_error("Solver mismatch");
        };
        for (size_t i = 0; i < da.size(); ++i) {
            close(da[i], db[i]);
            for (int k = 0; k < 2; ++k) {
                close(a.particles[i].position[k], b.particles[i].position[k]);
                close(a.particles[i].velocity[k], b.particles[i].velocity[k]);
            }
        }
    }
    auto require = [](bool value,const char* message) {
        if (!value) throw std::runtime_error(message);
    };
    // Kernel integral and derivative, independently of particle trajectories.
    double integral = 0;
    const float h = 0.08f;
    for (int i=0; i<10000; ++i) {
        float r = (i+0.5f)*h/10000;
        integral += 2*pi*r*kernel(r*r,h)*h/10000;
    }
    require(std::abs(integral-1)<1e-4,"Kernel is not normalized in 2D");
    for (float r : {0.01f,0.03f,0.06f}) {
        float epsilon = h*1e-4f;
        float derivative = (kernel((r+epsilon)*(r+epsilon),h)-kernel((r-epsilon)*(r-epsilon),h))/(2*epsilon);
        require(std::abs(derivative-kernel_gradient(r*r,h)*r)<0.004f*std::abs(derivative),"Kernel gradient mismatch");
    }
    Scene tank{0.04f,{}};
    tank.gravity = {0,0};
    for (int y=0; y<25; ++y) for (int x=0; x<40; ++x)
        tank.particles.push_back({{(x+0.5f)*tank.spacing,(y+0.5f)*tank.spacing},{}});
    auto density = step(tank,Search::grid);
    for (size_t i=0; i<density.size(); ++i) {
        require(std::abs(density[i]-rest_density)<0.5f,"Wall/corner density support is incomplete");
        require(std::hypot(tank.particles[i].velocity[0],tank.particles[i].velocity[1])<0.002f,"Resting tank accelerates without gravity");
    }
    Scene fall{0.04f,{{{0.8f,0.7f},{}}}};
    float elapsed = 0, expected_y = 0.7f, expected_v = 0;
    for (int i=0; i<100; ++i) {
        float dt = time_step(fall);
        elapsed += dt;
        expected_v += fall.gravity[1]*dt;
        expected_y += expected_v*dt;
        step(fall,Search::grid);
    }
    require(std::abs(fall.particles[0].position[1]-expected_y)<2e-5f &&
            std::abs(fall.particles[0].velocity[1]-expected_v)<2e-5f,"Free-fall trajectory mismatch");
    require(elapsed>0,"Time did not advance");
    for (int axis=0; axis<2; ++axis) for (int side=0; side<2; ++side) {
        Scene impact{0.04f,{{{0.8f,0.5f},{1.25f,1.25f}}}};
        impact.gravity = {0,0};
        float radius = 0.5f*impact.spacing;
        auto& particle = impact.particles[0];
        particle.position[axis] = side ? bounds[axis]-radius-1e-5f : radius+1e-5f;
        particle.velocity[axis] = side ? 4 : -4;
        float before = std::hypot(particle.velocity[0],particle.velocity[1]);
        step(impact,Search::grid);
        auto after = impact.particles[0];
        require(after.position[axis]>=radius && after.position[axis]<=bounds[axis]-radius,"Wall penetration");
        require(side ? after.velocity[axis]<=0 : after.velocity[axis]>=0,"Wall normal did not reverse");
        require(std::abs(after.velocity[1-axis]-1.25f)<1e-5f,"Free-slip wall changed tangential velocity");
        require(std::hypot(after.velocity[0],after.velocity[1])<=before,"Collision injected kinetic energy");
    }
    Scene pair{0.04f,{{{0.78f,0.5f},{1,0.2f}},{{0.82f,0.5f},{-1,-0.2f}}}};
    pair.gravity = {0,0};
    step(pair,Search::grid);
    Vec momentum{};
    float kinetic = 0;
    for (auto p : pair.particles) for (int k=0; k<2; ++k) {
        momentum[k] += p.velocity[k]; kinetic += p.velocity[k]*p.velocity[k];
    }
    require(std::hypot(momentum[0],momentum[1])<1e-5f,"Internal forces do not conserve linear momentum");
    require(kinetic<2.08f,"Viscosity did not dissipate kinetic energy");
    Scene fast{0.04f,{{{0.8f,0.5f},{100,0}}}};
    require(time_step(fast)<stable_step(fast.spacing),"CFL time step did not react to high velocity");
    Scene compressed{0.04f,{}};
    compressed.gravity = {0,0};
    for (int y=0; y<3; ++y) for (int x=0; x<3; ++x)
        compressed.particles.push_back({{0.78f+x*0.02f,0.48f+y*0.02f},{}});
    auto compressed_rho = step(compressed,Search::grid);
    Vec pressure_momentum{};
    for (auto p : compressed.particles) for (int k=0; k<2; ++k) pressure_momentum[k] += p.velocity[k];
    require(*std::max_element(compressed_rho.begin(),compressed_rho.end())>1000,"Pressure fixture was not compressed");
    require(std::hypot(pressure_momentum[0],pressure_momentum[1])<0.001f,"Pressure forces do not conserve momentum");
    Scene pool{0.04f,{}};
    for (int y=0; y<10; ++y) for (int x=0; x<40; ++x)
        pool.particles.push_back({{(x+0.5f)*0.04f,(y+0.5f)*0.04f},{}});
    double pool_time = 0;
    while (pool_time<2) {
        pool_time += time_step(pool);
        step(pool,Search::grid);
    }
    double mean_y=0,velocity_squared=0;
    for (auto p : pool.particles) {
        mean_y += p.position[1];
        velocity_squared += p.velocity[0]*p.velocity[0]+p.velocity[1]*p.velocity[1];
    }
    mean_y /= pool.particles.size();
    double rms_speed = std::sqrt(velocity_squared/pool.particles.size());
    require(std::abs(mean_y-0.2)<0.005 && rms_speed<0.05,"Hydrostatic pool did not settle near its initial volume");
    std::cout << "CPU physics: neighbors, trajectories, kernel, wall density, free fall, collision energy, momentum, viscosity, CFL and hydrostatic settling passed.\n";
    std::cout << "Hydrostatic mean height " << mean_y << ", RMS speed " << rms_speed << " m/s\n";
}

double milliseconds(int refinement, Search search) {
    std::array<double, 5> trials;
    for (auto& time : trials) {
        auto scene = dam_break(refinement);
        for (int i = 0; i < 3; ++i) step(scene, search);
        auto start = std::chrono::steady_clock::now();
        for (int i = 0; i < 10; ++i) step(scene, search);
        time = std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count()/10;
    }
    std::sort(trials.begin(), trials.end());
    return trials[2];
}

int main(int argc, char** argv) {
    std::string mode = argc >= 2 ? argv[1] : "";
    if (mode == "snapshot") {
        float viscosity = default_viscosity;
        int steps = -1, scale = 0;
        try {
            if (argc != 4 && argc != 5) throw std::invalid_argument("arguments");
            if (argc == 5) {
                size_t used = 0;
                viscosity = std::stof(argv[4], &used);
                if (used != std::string(argv[4]).size() || !(viscosity >= 0.0001f && viscosity <= 0.1f))
                    throw std::invalid_argument("viscosity");
            }
            size_t usedSteps = 0, usedScale = 0;
            steps = std::stoi(argv[2], &usedSteps);
            scale = std::stoi(argv[3], &usedScale);
            if (usedSteps != std::string(argv[2]).size() || usedScale != std::string(argv[3]).size()
                || steps < 0 || steps > 100000 || scale < 1 || scale > 6)
                throw std::invalid_argument("range");
        } catch (const std::exception&) {
            std::cerr << "Usage: sph snapshot STEPS(0...100000) SCALE(1...6) [VISCOSITY 0.0001...0.1]\n";
            return 1;
        }
        auto scene = dam_break(scale);
        scene.viscosity = viscosity;
        for (int t = 0; t < steps; ++t) step(scene, Search::grid);
        std::cout << "id,x,y,vx,vy\n" << std::setprecision(9);
        for (size_t i = 0; i < scene.particles.size(); ++i) {
            const auto& p = scene.particles[i];
            std::cout << i << ',' << p.position[0] << ',' << p.position[1]
                      << ',' << p.velocity[0] << ',' << p.velocity[1] << '\n';
        }
        return 0;
    }
    if (argc != 2) mode.clear();
    if (mode == "check") verify();
    else if (mode == "benchmark") {
        std::cout << "particles,all_pairs_ms,grid_ms,speedup\n";
        for (int scale : {1,2,3,4,6}) {
            double baseline = milliseconds(scale, Search::all_pairs);
            double grid = milliseconds(scale, Search::grid);
            std::cout << 96*scale*scale << ',' << baseline << ',' << grid << ',' << baseline/grid << '\n';
        }
    } else if (mode == "reference") {
        auto scene = dam_break();
        auto initial = scene.particles;
        auto densities = step(scene, Search::all_pairs);
        std::cout << "id,x0,y0,density0,x1,y1,vx1,vy1\n" << std::setprecision(9);
        for (size_t i = 0; i < initial.size(); ++i) {
            auto p = scene.particles[i];
            std::cout << i << ',' << initial[i].position[0] << ',' << initial[i].position[1]
                      << ',' << densities[i] << ',' << p.position[0] << ',' << p.position[1]
                      << ',' << p.velocity[0] << ',' << p.velocity[1] << '\n';
        }
    } else {
        std::cerr << "Usage: sph check | reference | benchmark | snapshot STEPS SCALE\n";
        return 1;
    }
}
