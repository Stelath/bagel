import shared;
import flow;

ConstantBuffer<Flow> flow;
#define FLOW_KEPT (flow.fresh != 0 || flow.moved != 0 ? 0 : 0.9 * pressure[id.x].x)
#include "flowpress.slang"
