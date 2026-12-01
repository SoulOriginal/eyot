// SPDX-License-Identifier: GPL-3.0-or-later
//
// Viscous split and merge. Draws the main shape and up to two detached
// circles as one field: signed distances of rounded rectangles joined by a polynomial smooth
// minimum, so a neck forms while the shapes are closer than the goo radius. Output: fill,
// solid edge, top highlight and an outside-only drop shadow, premultiplied. Used only while a
// split or merge runs; at rest the island is drawn with plain rectangles.
//
// Compile with the qsb of the oldest supported Qt (see shaders/build.sh).
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 itemSize;        // item size in logical px
    vec4 mainRect;        // x, y, width, height in item coordinates
    float mainRadius;
    float attached;       // 1: square top corners of the main shape
    vec4 circleA;         // x, y, width, height; width < 1 = absent
    vec4 circleB;
    float kA;             // smooth-minimum radius towards circle A (px, 0 = no neck)
    float kB;
    vec2 stretchA;        // scale of circle A along x and y about its centre
    vec2 stretchB;
    vec4 fillColor;       // premultiplied
    vec4 edgeColor;       // premultiplied
    float edgeWidth;
    vec4 highlightColor;  // premultiplied, alpha 0 = none
    vec4 shadowColor;     // premultiplied, alpha 0 = none
    float shadowBlur;
    float shadowOffsetY;
    float aa;             // one device pixel in logical px
};

float sdRoundRect(vec2 p, vec2 halfSize, float rTop, float rBottom)
{
    float r = p.y < 0.0 ? rTop : rBottom;
    r = min(r, min(halfSize.x, halfSize.y));
    vec2 q = abs(p) - halfSize + vec2(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - r;
}

// polynomial smooth minimum; shapes closer than k / 2 are joined by a neck
float smin(float a, float b, float k)
{
    if (k <= 0.0)
        return min(a, b);
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

float sdCircleShape(vec2 p, vec4 r, vec2 stretch)
{
    vec2 c = r.xy + 0.5 * r.zw;
    vec2 s = max(stretch, vec2(0.2));
    vec2 q = (p - c) / s;
    vec2 h = 0.5 * r.zw;
    float rad = 0.5 * min(r.z, r.w);
    return sdRoundRect(q, h, rad, rad) * min(s.x, s.y);
}

float field(vec2 p)
{
    vec2 mc = mainRect.xy + 0.5 * mainRect.zw;
    vec2 mh = 0.5 * mainRect.zw;
    float d = 1e6;
    if (mainRect.z >= 0.5 && mainRect.w >= 0.5)
        d = sdRoundRect(p - mc, mh, attached > 0.5 ? 0.0 : mainRadius, mainRadius);
    if (circleA.z >= 0.5)
        d = smin(d, sdCircleShape(p, circleA, stretchA), 2.0 * kA);
    if (circleB.z >= 0.5)
        d = smin(d, sdCircleShape(p, circleB, stretchB), 2.0 * kB);
    return d;
}

float coverage(float d)
{
    return clamp(0.5 - d / aa, 0.0, 1.0);
}

void main()
{
    vec2 p = qt_TexCoord0 * itemSize;
    float d = field(p);
    float cov = coverage(d);

    vec4 col = fillColor * cov;
    if (edgeWidth > 0.0 && edgeColor.a > 0.0) {
        float ring = cov - coverage(d + edgeWidth);
        col = edgeColor * ring + col * (1.0 - edgeColor.a * ring);
    }
    if (highlightColor.a > 0.0) {
        float hl = cov * (1.0 - coverage(field(p - vec2(0.0, 1.0))));
        col = highlightColor * hl + col * (1.0 - highlightColor.a * hl);
    }
    if (shadowColor.a > 0.0 && shadowBlur > 0.0) {
        float sigma = 0.5 * shadowBlur;
        float ds = field(p - vec2(0.0, shadowOffsetY));
        // Gaussian edge profile 0.5 erfc(d / (sigma sqrt 2)) with erf(x) ~ tanh(1.2028 x);
        // tanh written out for GLSL ES 1.00
        float x = clamp(2.0 * 1.2028 * ds / (sigma * 1.41421), -30.0, 30.0);
        float s = 1.0 / (exp(x) + 1.0);
        col += shadowColor * s * (1.0 - cov);
    }
    fragColor = col * qt_Opacity;
}
