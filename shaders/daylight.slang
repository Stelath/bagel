import lighting;

struct Daylight : ILights {
    static uint count() { return 0; }
    static Light at(uint i, float3 position) { return (Light)0; }
};
