// SPDX-License-Identifier: GPL-3.0-or-later
//
// Edge styling of one resting shape (the edge.* and shadow.* tokens): a gradient or solid edge
// ring, a one-pixel inner highlight along the top and a drop shadow drawn only outside the
// shape, so it does not darken a translucent fill. The fill itself is a plain Rectangle
// underneath. Output premultiplied.
//
// Compile with the qsb of the oldest supported Qt (see shaders/build.sh).
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 itemSize;        // item size in logical px
    vec4 shapeRect;       // x, y, width, height in item coordinates
    float radius;
    float attached;       // 1: square top corners
    vec4 edgeColor;       // premultiplied, used when gradient is off
    float edgeWidth;
    float gradient;       // 1: edge from the gradient stops
    float angle;          // gradient angle in radians (CSS convention: 0 = to top, clockwise)
    vec4 stop0;
    vec4 stop1;
    vec4 stop2;
    vec4 stop3;
    vec4 stopPos;         // positions of the four stops, ascending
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

float field(vec2 p)
{
    vec2 c = shapeRect.xy + 0.5 * shapeRect.zw;
    return sdRoundRect(p - c, 0.5 * shapeRect.zw, attached > 0.5 ? 0.0 : radius, radius);
}

float coverage(float d)
{
    return clamp(0.5 - d / aa, 0.0, 1.0);
}

vec4 gradientAt(vec2 p)
{
    vec2 dir = vec2(sin(angle), -cos(angle));
    vec2 c = shapeRect.xy + 0.5 * shapeRect.zw;
    float len = abs(shapeRect.z * dir.x) + abs(shapeRect.w * dir.y);
    float t = clamp(dot(p - c, dir) / max(len, 1.0) + 0.5, 0.0, 1.0);
    if (t <= stopPos.x)
        return stop0;
    if (t <= stopPos.y)
        return mix(stop0, stop1, (t - stopPos.x) / max(stopPos.y - stopPos.x, 1e-4));
    if (t <= stopPos.z)
        return mix(stop1, stop2, (t - stopPos.y) / max(stopPos.z - stopPos.y, 1e-4));
    if (t <= stopPos.w)
        return mix(stop2, stop3, (t - stopPos.z) / max(stopPos.w - stopPos.z, 1e-4));
    return stop3;
}

void main()
{
    vec2 p = qt_TexCoord0 * itemSize;
    float d = field(p);
    float cov = coverage(d);

    vec4 col = vec4(0.0);
    if (edgeWidth > 0.0) {
        float ring = cov - coverage(d + edgeWidth);
        vec4 e = gradient > 0.5 ? gradientAt(p) : edgeColor;
        col = e * ring;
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
