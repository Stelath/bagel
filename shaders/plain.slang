import shared;
import lighting;

struct Plain : ITextures {
    static Shift shift(Material m, float3 place) {
        Shift none = { 0, 0, 0 };
        return none;
    }
};
