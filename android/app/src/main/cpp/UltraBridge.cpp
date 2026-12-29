#include <jni.h>
#include <UltraLuau.h>
#include <headunit/theme/scene.hpp>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <stdexcept>
#include <string>

namespace g = headunit::theme::graphics;

namespace {
struct Png {
    int id;
    std::vector<uint8_t> bytes;
};

// The scene and its bitmap dictionary belong to one worker. Never send native
// layer pointers to the UI. UltraCanvas reads this bounded, little-endian tree.
struct Frame {
    int nodes = 0;
    std::vector<uint8_t> data;
    void bytes(const void* p, size_t n) {
        if (!n) return;
        if (data.size() + n > 16 * 1024 * 1024) throw std::length_error("scene output");
        auto start = static_cast<const uint8_t*>(p);
        data.insert(data.end(), start, start+n);
    }
    void i(uint32_t v) { bytes(&v, 4); }
    void f(float v) { bytes(&v, 4); }
    void point(g::Point p) { f(p.x); f(p.y); }
    void color(g::Color c) {
        auto part = [](double v) { return uint32_t(std::clamp(v, 0., 1.) * 255 + .5); };
        i(part(c.a)<<24 | part(c.r)<<16 | part(c.g)<<8 | part(c.b));
    }
    void layer(const g::Layer& l, int depth) {
        if (++nodes > 4096 || depth > 64) throw std::length_error("scene depth");
        auto t = l.local_transform();
        if (l.hidden || l.opacity <= .001 || std::abs(t.a*t.d-t.b*t.c)<1e-12) {
            i(0);
            return;
        }
        i(1);
        f(t.a); f(t.c); f(t.tx); f(t.b); f(t.d); f(t.ty);
        point(l.bounds.origin); f(l.bounds.size.width); f(l.bounds.size.height);
        f(l.corner_radius); f(l.opacity); i(unsigned(l.blend));
        i((l.clip ? 1 : 0) | (l.needs_group(l.opacity) ? 2 : 0) | (l.antialiased ? 4 : 0));
        color(l.background);
        i(l.path ? l.path->segments.size() : 0);
        if (l.path && !l.path->segments.empty()) {
            color(l.fill); color(l.stroke); f(l.line_width); f(l.stroke_start); f(l.stroke_end);
            i(unsigned(l.fill_rule)); i(unsigned(l.cap)); i(unsigned(l.join));
            for (const auto& seg : l.path->segments) {
                i(unsigned(seg.type)); point(seg.p); point(seg.c1); point(seg.c2);
                f(seg.radius); f(seg.start); f(seg.end); i(seg.clockwise);
            }
        }
        i(l.stops.size());
        if (!l.stops.empty()) {
            i(unsigned(l.gradient_kind)); point(l.gradient_start); point(l.gradient_end);
            for (const auto& stop : l.stops) { color(stop.color); f(stop.location); }
        }
        if (l.image && l.image->native && l.image->dial_art != g::Image::DialArt::rpmOnly) {
            auto& png = *static_cast<Png*>(l.image->native.get());
            i(png.id); i(png.bytes.size()); bytes(png.bytes.data(), png.bytes.size());
            png.bytes.clear();
            color(l.tint);
            i(l.image->dial_art == g::Image::DialArt::ringWithRPM);
        } else i(0);
        i(l.children.size());
        for (const auto& child : l.children) layer(*child, depth+1);
        color(l.border); f(l.border_width);
        i(l.mask != nullptr);
        if (l.mask) layer(*l.mask, depth+1);
    }
};
CWScene* scene(jlong handle) { return reinterpret_cast<CWScene*>(handle); }
}

void cw_android_png(g::Image& image, std::span<const uint8_t> data) {
    static std::atomic<int> next{1};
    auto png = std::make_shared<Png>();
    png->id = next++;
    png->bytes.assign(data.begin(), data.end());
    image.native = png;
}

int cw_android_draw(void* context, const g::Layer& layer) {
    auto& frame = *static_cast<Frame*>(context);
    frame.layer(layer, 0);
    return frame.nodes;
}

#define BRIDGE(name) Java_com_example_carwithin_UltraBridge_##name
extern "C" JNIEXPORT jlong JNICALL BRIDGE(create)(JNIEnv*, jobject) {
    return reinterpret_cast<jlong>(cw_scene_create());
}
extern "C" JNIEXPORT void JNICALL BRIDGE(destroy)(JNIEnv*, jobject, jlong h) {
    cw_scene_free(scene(h));
}
extern "C" JNIEXPORT jboolean JNICALL BRIDGE(add)(JNIEnv* e, jobject, jlong h, jstring path, jbyteArray data) {
    auto name = e->GetStringUTFChars(path, nullptr);
    if (!name) return false;
    auto p = e->GetByteArrayElements(data, nullptr);
    bool ok = p && cw_scene_add(scene(h), name, reinterpret_cast<uint8_t*>(p), e->GetArrayLength(data)) == 1;
    if (p) e->ReleaseByteArrayElements(data, p, JNI_ABORT);
    e->ReleaseStringUTFChars(path, name);
    return ok;
}
extern "C" JNIEXPORT jboolean JNICALL BRIDGE(start)(JNIEnv* e, jobject, jlong h, jstring id, jstring palette, jint scale, jboolean power) {
    auto layout = e->GetStringUTFChars(id, nullptr);
    if (!layout) return false;
    auto color = e->GetStringUTFChars(palette, nullptr);
    bool ok = color && cw_scene_start_gauge(scene(h), "Cluster_Display", layout, color,
                                            1, scale, int(std::round(scale / 1.609344)), power) == 1;
    if (color) e->ReleaseStringUTFChars(palette, color);
    e->ReleaseStringUTFChars(id, layout);
    return ok;
}
extern "C" JNIEXPORT jbyteArray JNICALL BRIDGE(render)(JNIEnv* e, jobject, jlong h, jdouble time,
                                                      jint kmh, jint soc, jint range, jdouble rearC) {
    auto s = scene(h);
    double fraction = std::clamp(soc, 0, 100) / 100.;
    auto n = cw_scene_tick_instruments_ranges(s, time, kmh, soc, 100, fraction, -1, range,
                                              rearC, -273.15, 0, soc >= 0 && soc <= 15 ? fraction : 0, 0, 0);
    if (n < 0) return nullptr;
    if (n < 8) return e->NewByteArray(0);
    Frame frame;
    if (cw_scene_draw(s, &frame) <= 0) return nullptr;
    auto result = e->NewByteArray(frame.data.size());
    if (result) e->SetByteArrayRegion(result, 0, frame.data.size(), reinterpret_cast<const jbyte*>(frame.data.data()));
    return result;
}
