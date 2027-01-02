import shared;
import cascade;

ConstantBuffer<Basin> basin;
#define FLOW_SIZE BOX
#define FLOW_CELL basin.grid.z
#define FLOW_KEPT (basin.sun.w > 0 ? 0 : 0.9 * pressure[id.x].x)
#define FLOW_FLOOR 4
#define FLOW_LEAK basin.clear.w
uint3 flowCell(uint i) { return uint3(i%128,(i/128)%40,i/5120); }
uint flowAt(uint3 c) { return c.x+128*(c.y+40*c.z); }
#include "flowpress.slang"
