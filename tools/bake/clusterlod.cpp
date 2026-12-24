// The one translation unit that compiles meshoptimizer's clusterlod.h; tools/bake/meshopt.zig declares what it exports.
#include "meshoptimizer.h"

// clodBuild's last resort joins vertices by place alone, so what is left of a textured group shows parts of the texture
// from anywhere in it, and a flat one is still said to have no error. A texture's error then is the size of the group.
static thread_local bool textured = false;
static size_t simplifySloppy(unsigned int* destination, const unsigned int* indices, size_t index_count, const float* positions, size_t vertex_count, size_t stride, const unsigned char* locks, size_t target_index_count, float target_error, float* error)
{
	size_t count = meshopt_simplifySloppy(destination, indices, index_count, positions, vertex_count, stride, locks, target_index_count, target_error, error);
	if (textured && *error < 1)
		*error = 1;
	return count;
}
#define meshopt_simplifySloppy simplifySloppy
#define CLUSTERLOD_IMPLEMENTATION
#include "clusterlod.h"

// clodBuild for a mesh whose texture must stay in place as it simplifies.
extern "C" void clodBuildTextured(clodConfig config, clodMesh mesh, void* context, clodOutput output)
{
	textured = true;
	clodBuild(config, mesh, context, output);
	textured = false;
}

// The bake's triangle budget: one simplification of a whole mesh by clodBuild's own step, with its UV seam
// protection and, when config.simplify_dilate_borders is set, its border dilation, which moves positions in
// mesh.vertex_positions. Lives here because clod::simplify and clod::dilateBorders are private to this file.
// Writes at most mesh.index_count indices to `destination` and returns how many; `error` is in mesh units.
extern "C" size_t clodSimplify(clodConfig config, clodMesh mesh, size_t target_index_count, unsigned int* destination, float* error)
{
	using namespace clod;

	std::vector<unsigned int> remap(mesh.vertex_count);
	meshopt_generatePositionRemap(&remap[0], mesh.vertex_positions, mesh.vertex_count, mesh.vertex_positions_stride);

	// As clodBuild sets them up, without its group boundaries: protect bits on UV seams, then the caller's locks.
	std::vector<unsigned char> locks(mesh.vertex_count);
	size_t max_attributes = mesh.vertex_attributes_stride / sizeof(float);
	for (size_t i = 0; i < mesh.vertex_count; ++i)
	{
		unsigned int r = remap[i];
		for (size_t j = 0; j < max_attributes; ++j)
			if (r != i && (mesh.attribute_protect_mask & (1u << j)) && mesh.vertex_attributes[i * max_attributes + j] != mesh.vertex_attributes[r * max_attributes + j])
				locks[i] |= meshopt_SimplifyVertex_Protect;
		if (mesh.vertex_lock)
			locks[i] |= mesh.vertex_lock[i];
	}

	std::vector<unsigned int> indices(mesh.indices, mesh.indices + mesh.index_count), simplified;
	*error = 0;
	simplify(simplified, config, mesh, indices, locks, target_index_count, error);
	if (config.simplify_dilate_borders)
	{
		clodBounds bounds = {};
		std::vector<float> offsets(mesh.vertex_count * 4);
		std::vector<unsigned long long> table;
		dilateBorders(mesh, indices, simplified, locks, remap, bounds, offsets, table);
	}
	memcpy(destination, simplified.data(), simplified.size() * sizeof(unsigned int));
	return simplified.size();
}
