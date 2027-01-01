import shared;
import plume;

ConstantBuffer<Plume> plume;
#define FLOW_SIZE plume.size.xyz
#define FLOW_CELL plume.corner.w
#define FLOW_KEPT (plume.turn.w != 0 || any(c + plume.shift.xyz < 0) || any(c + plume.shift.xyz >= int3(FLOW_SIZE)) ? 0 : pressure[flowAt(uint3(c))].x)
uint3 flowCell(uint i) { return uint3(i % plume.size.x, i / plume.size.x % plume.size.y, i / (plume.size.x * plume.size.y)); }
uint flowAt(uint3 c) { c = (c + plume.turn.xyz) % plume.size.xyz; return c.x + plume.size.x * (c.y + plume.size.y * c.z); }
#include "flowpress.slang"
