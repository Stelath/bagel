// Grains that come down on loose ground lie on it from then on (src/render/pack.zig): those that go under its surface unseen,
// and with LANDED those that came to rest where the picture shows it (shaders/grainfly.slang). Each leaves a heap of what it
// weighs, which slides out from there.
import shared;
import grain;
import pack;

ConstantBuffer<Pack> pack;
ConstantBuffer<Flight> flight;
Texture2D<float> heights;
Texture2D<float4> shape;
RWStructuredBuffer<Atomic<uint>> fallen;
RWStructuredBuffer<Atomic<uint>> lively;
#ifdef LANDED
StructuredBuffer<Landing> landings;
StructuredBuffer<uint> tally;
#else
RWStructuredBuffer<Grain> grains;
#endif

float topAt(int2 cell) { return shape.Load(int3(cell & (PACK_SIDE - 1), 0)).x; }

void lay(float3 at, float mass, GrainKind k, uint seed) {
    // What stands for many lies as wide as those had drifted.
    float spread = min(0.5 * wideOf(k, 0.5), 0.05);
    float room = mass / (k.many > 1 ? pack.weighs : max(pack.weighs, k.colour.w)); // a clod keeps its own
    float wide = max(pow(room / 2.09, 1.0 / 3.0), spread);
    int n = min(int(wide / pack.cell), 5);
    int2 c = int2(floor(at.xz / pack.cell));
    float sum = 0;
    for (int pass = 0; pass < 2; pass++) {
        [loop] for (int j = -n; j <= n; j++) [loop] for (int i = -n; i <= n; i++) {
            float w = sqrt(max(1 - float(i * i + j * j) / (float(n * n) + 0.5), 0));
            if (w <= 0) continue;
            if (pass == 0) {
                sum += w;
                continue;
            }
            int2 cell = c + int2(i, j);
            if (!inSquare(pack, cell)) continue;
            uint much = uint(w / sum * room / (pack.cell * pack.cell * PACK_UNIT) * float(PACK_PART) + random(seed));
            if (much == 0) continue;
            fallen[heapAt(cell)].add(much);
            lively[slotAt(cell)].max(pack.frame + 8);
        }
    }
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
#ifdef LANDED
    if (id.x >= min(tally[TALLY_LANDINGS], MAX_LANDINGS)) return;
    Landing l = landings[id.x];
    int2 cell = int2(floor(l.at.xz / pack.cell));
    if (l.mass <= 0 || !inSquare(pack, cell)) return;
    // And not on what stands on it.
    if (abs(l.at.y - laidAt(heights, pack, l.at.xz).x - topAt(cell)) < 0.06) lay(l.at, l.mass, flight.kinds[l.kind], id.x * 7919u ^ pack.frame);
#else
    if (id.x >= flight.total) return;
    Grain g = grains[id.x];
    float radius = radiusOf(g);
    if (radius <= 0 || lies(g)) return;
    int2 cell = int2(floor(g.at.xz / pack.cell));
    if (!inSquare(pack, cell)) return;
    float3 laid = laidAt(heights, pack, g.at.xz);
    float top = topAt(cell);
    float under = laid.x + top - g.at.y + min(radius, 0.01);
    if (under <= 0) return;
    float3 v = velocityOf(g);
    GrainKind k = flight.kinds[kindOf(g)];
    float2 slope = laid.yz + float2(topAt(cell + int2(2, 0)) - topAt(cell - int2(2, 0)), topAt(cell + int2(0, 2)) - topAt(cell - int2(0, 2))) / (4 * pack.cell);
    float struck;
    bool still = meet(v, normalize(float3(-slope.x, 1, -slope.y)), 0, k, struck);
    g.at.y += under;
    if (still) {
        lay(g.at, g.mass, k, g.seed ^ pack.frame);
        g.form = k.look.w > 0 ? formOf(radius, kindOf(g), true) : 0;
        v = 0;
    }
    g.flight = flightOf(v, still ? 0 : ageOf(g));
    grains[id.x] = g;
#endif
}
