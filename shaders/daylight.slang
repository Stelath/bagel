// The engine's own lights, the part `lights` when a game picks no other: none but the sun and the sky, which every game
// has. The loop over them folds away.
import lighting;

struct Daylight : ILights {
    static uint count() { return 0; }
    static Light at(uint i, float3 position) { return (Light)0; }
};
