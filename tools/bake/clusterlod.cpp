#include "meshoptimizer.h"

#include <algorithm>
#include <math.h>
#include <string.h>
#include <utility>
#include <vector>

struct Point
{
	float x[3];
};
static thread_local std::vector<std::pair<unsigned int, Point> > grown;
static thread_local bool foliage = false;
static thread_local bool solid = false;

static size_t thinLeaves(unsigned int* destination, const unsigned int* indices, size_t index_count, const float* positions, size_t stride, const unsigned char* locks, size_t target_index_count, float* error)
{
	std::vector<Point> points(index_count);
	for (size_t i = 0; i < index_count; ++i)
		memcpy(points[i].x, positions + indices[i] * (stride / sizeof(float)), sizeof(Point));
	std::vector<unsigned int> piece(index_count);
	meshopt_generatePositionRemap(piece.data(), points[0].x, index_count, sizeof(Point));
	auto root = [&](unsigned int v) {
		while (piece[v] != v)
			v = piece[v] = piece[piece[v]];
		return v;
	};
	for (unsigned int i = 0; i < index_count; i += 3)
		for (unsigned int k = 1; k < 3; ++k)
			piece[root(i + k)] = root(i);

	struct Leaf
	{
		Point middle, way, low, high;
		unsigned int size;
		Point centre, face;
		float area, along, across, longer, wider;
		bool locked;
	};
	std::vector<Leaf> leaves;
	std::vector<unsigned int> leaf(index_count, ~0u), number(index_count);
	for (unsigned int i = 0; i < index_count; ++i)
	{
		unsigned int& n = leaf[root(i)];
		if (n == ~0u)
		{
			n = unsigned(leaves.size());
			leaves.push_back({});
		}
		number[i] = n;
		leaves[n].size++;
		for (size_t a = 0; a < 3; ++a)
			leaves[n].middle.x[a] += points[i].x[a];
		if (i % 3 == 0)
		{
			const float *p = points[i].x, *q = points[i + 1].x, *r = points[i + 2].x;
			float u[3] = {q[0] - p[0], q[1] - p[1], q[2] - p[2]}, v[3] = {r[0] - p[0], r[1] - p[1], r[2] - p[2]};
			float x = u[1] * v[2] - u[2] * v[1], y = u[2] * v[0] - u[0] * v[2], z = u[0] * v[1] - u[1] * v[0];
			float twice = sqrtf(x * x + y * y + z * z), facing[3] = {x, y, z};
			leaves[n].area += 0.5f * twice;
			for (size_t a = 0; a < 3; ++a)
				leaves[n].centre.x[a] += twice * (p[a] + q[a] + r[a]) / 3, leaves[n].face.x[a] += facing[a];
		}
	}
	if (leaves.size() < 16 || target_index_count >= leaves.size() * 6)
		return 0;
	for (Leaf& l : leaves)
		for (float& a : l.middle.x)
			a /= float(l.size);

	Point low = points[0], high = points[0];
	auto along = [&](unsigned int i) {
		const Leaf& l = leaves[number[i]];
		return (points[i].x[0] - l.middle.x[0]) * l.way.x[0] + (points[i].x[1] - l.middle.x[1]) * l.way.x[1] + (points[i].x[2] - l.middle.x[2]) * l.way.x[2];
	};
	auto across = [&](unsigned int i, float t) {
		const Leaf& l = leaves[number[i]];
		float x = points[i].x[0] - l.middle.x[0] - l.way.x[0] * t, y = points[i].x[1] - l.middle.x[1] - l.way.x[1] * t, z = points[i].x[2] - l.middle.x[2] - l.way.x[2] * t;
		return sqrtf(x * x + y * y + z * z);
	};
	for (unsigned int i = 0; i < index_count; ++i)
	{
		Leaf& l = leaves[number[i]];
		l.locked |= (locks[indices[i]] & meshopt_SimplifyVertex_Lock) != 0;
		float far = across(i, 0);
		if (far > l.along)
			l.along = far, l.way = points[i];
		for (size_t a = 0; a < 3; ++a)
			low.x[a] = std::min(low.x[a], points[i].x[a]), high.x[a] = std::max(high.x[a], points[i].x[a]);
	}
	for (Leaf& l : leaves)
		for (size_t a = 0; a < 3; ++a)
			l.way.x[a] = l.along > 0 ? (l.way.x[a] - l.middle.x[a]) / l.along : 0;
	for (unsigned int i = 0; i < index_count; ++i)
		leaves[number[i]].across = std::max(leaves[number[i]].across, across(i, along(i)));

	std::vector<unsigned int> corners(indices, indices + index_count);
	if (solid)
	{
		struct Ends
		{
			unsigned int at[3] = {~0u, ~0u, ~0u};
			float far[3] = {-INFINITY, -INFINITY, -INFINITY}, foot = INFINITY;
			Point side;
			bool made = false;
		};
		std::vector<Ends> ends(leaves.size());
		for (size_t n = 0; n < leaves.size(); ++n)
		{
			const float *f = leaves[n].face.x, *w = leaves[n].way.x;
			float s[3] = {f[1] * w[2] - f[2] * w[1], f[2] * w[0] - f[0] * w[2], f[0] * w[1] - f[1] * w[0]}, size = sqrtf(s[0] * s[0] + s[1] * s[1] + s[2] * s[2]);
			bool sheet = sqrtf(f[0] * f[0] + f[1] * f[1] + f[2] * f[2]) > leaves[n].area;
			for (size_t a = 0; a < 3; ++a)
				ends[n].side.x[a] = sheet && size > 0 ? s[a] / size : 0;
		}
		for (unsigned int i = 0; i < index_count; ++i)
		{
			Ends& e = ends[number[i]];
			float t = along(i);
			e.foot = std::min(e.foot, t);
			if (t > e.far[0])
				e.far[0] = t, e.at[0] = i;
		}
		for (unsigned int i = 0; i < index_count; ++i)
		{
			Ends& e = ends[number[i]];
			if (memcmp(points[i].x, points[e.at[0]].x, sizeof(Point)) == 0)
				continue;
			const float *p = points[i].x, *m = leaves[number[i]].middle.x, *s = e.side.x;
			float x = (p[0] - m[0]) * s[0] + (p[1] - m[1]) * s[1] + (p[2] - m[2]) * s[2];
			if (x > e.far[1])
				e.far[1] = x, e.at[1] = i;
			if (-x > e.far[2])
				e.far[2] = -x, e.at[2] = i;
		}
		const std::vector<Point> whole = points;
		size_t count = 0;
		for (unsigned int i = 0; i < index_count; i += 3)
		{
			unsigned int n = number[i];
			Leaf& l = leaves[n];
			Ends& e = ends[n];
			if (l.size == 3 || l.locked || !(e.far[1] > -e.far[2]))
			{
				for (unsigned int k = 0; k < 3; ++k, ++count)
					corners[count] = indices[i + k], number[count] = n, points[count] = whole[i + k];
				continue;
			}
			if (e.made)
				continue;
			e.made = true;
			float high = 1.06f * (e.far[0] - e.foot), half = l.area / high;
			for (unsigned int k = 0; k < 3; ++k, ++count)
			{
				corners[count] = indices[e.at[k]], number[count] = n;
				for (size_t a = 0; a < 3; ++a)
					points[count].x[a] = l.centre.x[a] / (2 * l.area) + l.way.x[a] * high * (k == 0 ? 2.f / 3 : -1.f / 3) + e.side.x[a] * half * (k == 0 ? 0.f : k == 1 ? 1.f : -1.f);
			}
		}
		for (size_t n = 0; n < leaves.size(); ++n)
			if (ends[n].made)
			{
				leaves[n].size = 3;
				for (size_t a = 0; a < 3; ++a)
					leaves[n].middle.x[a] = leaves[n].centre.x[a] / (2 * leaves[n].area);
			}
		index_count = count;
	}

	std::vector<unsigned int> place(leaves.size()), order(leaves.size());
	meshopt_spatialSortRemap(place.data(), leaves[0].middle.x, leaves.size(), sizeof(Leaf));
	for (unsigned int n = 0; n < place.size(); ++n)
		order[place[n]] = n;
	std::vector<bool> keep(leaves.size());
	size_t seen = 0, kept = 0, left = 0;
	float area = 0, kept_area = 0;
	for (unsigned int n : order)
	{
		seen += leaves[n].size;
		area += leaves[n].area;
		keep[n] = (kept + leaves[n].size) * index_count <= seen * target_index_count;
		if (!keep[n])
			continue;
		kept += leaves[n].size;
		kept_area += leaves[n].area;
		left++;
	}
	if (!(kept_area > 0))
		return 0;
	float by = area / kept_area, width = 0;
	for (Leaf& l : leaves)
	{
		float slim = l.across > 0 ? l.along / l.across : 1;
		l.wider = std::min(by, sqrtf(by * slim));
		l.longer = by / l.wider;
		width += l.area * sqrtf(l.area * by * l.wider / (slim * l.longer)) / area;
		l.low.x[0] = l.low.x[1] = l.low.x[2] = INFINITY;
		l.high.x[0] = l.high.x[1] = l.high.x[2] = -INFINITY;
	}
	for (unsigned int i = 0; i < index_count; ++i)
	{
		Leaf& l = leaves[number[i]];
		float t = along(i);
		for (size_t a = 0; a < 3; ++a)
		{
			float on = l.way.x[a] * t, off = points[i].x[a] - l.middle.x[a] - on;
			points[i].x[a] = l.middle.x[a] + on * l.longer + off * l.wider;
			l.low.x[a] = std::min(l.low.x[a], points[i].x[a]);
			l.high.x[a] = std::max(l.high.x[a], points[i].x[a]);
		}
	}
	size_t count = 0;
	for (unsigned int i = 0; i < index_count; ++i)
	{
		const Leaf& l = leaves[number[i]];
		if (!keep[number[i]])
			continue;
		for (size_t a = 0; a < 3 && !l.locked; ++a)
			points[i].x[a] += std::max(low.x[a] - l.low.x[a], 0.f) - std::max(l.high.x[a] - high.x[a], 0.f);
		for (size_t a = 0; a < 3; ++a)
			points[i].x[a] = std::min(std::max(points[i].x[a], low.x[a]), high.x[a]);
		if (!(locks[corners[i]] & meshopt_SimplifyVertex_Lock))
			grown.push_back({corners[i], points[i]});
		destination[count++] = corners[i];
	}
	*error = (left == leaves.size() ? 0.35f : 0.5f) * width;
	return count;
}

static size_t simplifyWithAttributes(unsigned int* destination, const unsigned int* indices, size_t index_count, const float* positions, size_t vertex_count, size_t stride, const float* attributes, size_t attribute_stride, const float* weights, size_t weight_count, const unsigned char* locks, size_t target_index_count, float target_error, unsigned int options, float* error)
{
	if (foliage)
		if (size_t count = thinLeaves(destination, indices, index_count, positions, stride, locks, target_index_count, error))
			return count;
	return meshopt_simplifyWithAttributes(destination, indices, index_count, positions, vertex_count, stride, attributes, attribute_stride, weights, weight_count, locks, target_index_count, target_error, options, error);
}

// clodBuild's last resort joins vertices by place alone, so what is left of a textured group shows parts of the texture
// from anywhere in it.
static thread_local bool textured = false;
static size_t simplifySloppy(unsigned int* destination, const unsigned int* indices, size_t index_count, const float* positions, size_t vertex_count, size_t stride, const unsigned char* locks, size_t target_index_count, float target_error, float* error)
{
	size_t count = meshopt_simplifySloppy(destination, indices, index_count, positions, vertex_count, stride, locks, target_index_count, target_error, error);
	if (textured && *error < 1)
		*error = 1;
	return count;
}
#define meshopt_simplifyWithAttributes simplifyWithAttributes
#define meshopt_simplifySloppy simplifySloppy
#define CLUSTERLOD_IMPLEMENTATION
#include "clusterlod.h"

extern "C" void clodBuildTextured(clodConfig config, clodMesh mesh, void* context, clodOutput output)
{
	textured = true;
	clodBuild(config, mesh, context, output);
	textured = false;
}

// clodBuild's border dilation grows small leaves by as much as large ones and takes those that have grown already for lost
// area.
static void buildFoliage(clodConfig config, clodMesh mesh, void* context, clodOutput output)
{
	static thread_local clodOutput told;
	static thread_local const clodMesh* moving;
	told = output;
	moving = &mesh;
	config.simplify_dilate_borders = false;
	foliage = true;
	clodBuild(config, mesh, context, [](void* to, clodGroup group, const clodCluster* clusters, size_t count) {
		int id = told(to, group, clusters, count);
		for (const std::pair<unsigned int, Point>& g : grown)
			memcpy(const_cast<float*>(moving->vertex_positions) + g.first * (moving->vertex_positions_stride / sizeof(float)), g.second.x, sizeof(Point));
		grown.clear();
		return id;
	});
	foliage = false;
}
extern "C" void clodBuildFoliage(clodConfig config, clodMesh mesh, void* context, clodOutput output)
{
	buildFoliage(config, mesh, context, output);
}
extern "C" void clodBuildSolidFoliage(clodConfig config, clodMesh mesh, void* context, clodOutput output)
{
	solid = true;
	buildFoliage(config, mesh, context, output);
	solid = false;
}

extern "C" size_t clodSimplify(clodConfig config, clodMesh mesh, size_t target_index_count, bool thin, unsigned int* destination, float* error)
{
	using namespace clod;

	std::vector<unsigned int> remap(mesh.vertex_count);
	meshopt_generatePositionRemap(&remap[0], mesh.vertex_positions, mesh.vertex_count, mesh.vertex_positions_stride);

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
	foliage = thin;
	simplify(simplified, config, mesh, indices, locks, target_index_count, error);
	foliage = false;
	for (const std::pair<unsigned int, Point>& g : grown)
		memcpy(const_cast<float*>(mesh.vertex_positions) + g.first * (mesh.vertex_positions_stride / sizeof(float)), g.second.x, sizeof(Point));
	if (config.simplify_dilate_borders && grown.empty())
	{
		clodBounds bounds = {};
		std::vector<float> offsets(mesh.vertex_count * 4);
		std::vector<unsigned long long> table;
		dilateBorders(mesh, indices, simplified, locks, remap, bounds, offsets, table);
	}
	grown.clear();
	memcpy(destination, simplified.data(), simplified.size() * sizeof(unsigned int));
	return simplified.size();
}
