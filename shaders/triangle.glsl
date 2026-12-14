// shortcut: GLSL for the Vulkan backend only because Homebrew has no slangc, port to triangle.slang in milestone 1.
// Compiled once per stage: -S vert -DVERTEX, then -S frag -DFRAGMENT.
#version 450

#ifdef VERTEX
const vec2 positions[3] = vec2[](vec2(0.0, 0.5), vec2(-0.5, -0.5), vec2(0.5, -0.5));
const vec3 colors[3] = vec3[](vec3(1, 0, 0), vec3(0, 1, 0), vec3(0, 0, 1));
layout(location = 0) out vec3 color;
void main() {
    gl_Position = vec4(positions[gl_VertexIndex], 0, 1);
    color = colors[gl_VertexIndex];
}
#else
layout(location = 0) in vec3 color;
layout(location = 0) out vec4 frag;
void main() {
    frag = vec4(color, 1);
}
#endif
