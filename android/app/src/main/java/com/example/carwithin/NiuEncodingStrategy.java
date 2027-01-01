package com.example.carwithin;

/** Match the declared H.264 level to frame size and frame rate. */
final class NiuEncodingStrategy {
    private NiuEncodingStrategy() {}

    static int spsLevelFor(int width, int height, int fps) {
        long macroblocks = ((width + 15L) / 16L) * ((height + 15L) / 16L);
        long maxFpsForLevel22 = macroblocks > 0L ? 40_500L / macroblocks : 0L;
        return fps > 0 && fps <= maxFpsForLevel22 ? 22 : 30;
    }
}
