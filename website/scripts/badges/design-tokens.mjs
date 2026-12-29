/**
 * Badge design tokens - colors, dimensions, and icon paths.
 * @module badges/design-tokens
 */

/** Brand colors */
export const COLORS = {
  accent: "#FACC15",
  surface: "#0A0A0B",
  surfaceLight: "#FFFFFF",
  divider: "#222326",
  text: "#E6E6E6",
  textLight: "#111111",
  success: "#22C55E",
  warning: "#EAB308",
  error: "#EF4444",
  info: "#3B82F6",
  muted: "#64748B",
  purple: "#A855F7",
};

/** Glue drop symbol path */
export const SYMBOL_PATH =
  "M32 4 C32 4, 52 24, 52 36 C52 48, 43.3 58, 32 58 C20.7 58, 12 48, 12 36 C12 24, 32 4, 32 4Z";

/**
 * Source-space bounding box of [SYMBOL_PATH]. Used by the generator to place
 * the icon's visible left edge at exact `textPadX` and vertically center the
 * visible glyph inside the badge height.
 */
export const SYMBOL_VIEWBOX = { xMin: 12, yMin: 4, width: 40, height: 54 };

/** Font family for badges */
export const FONT_FAMILY =
  "'Inter', ui-sans-serif, system-ui, -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif";

/**
 * Per-style layout constants. The generator (`generate.mjs`) measures true
 * proportional glyph widths and derives every rect width and centered text
 * anchor from these tokens:
 *
 *   [textPadX][icon][iconTextGap][label][textPadX] | [textPadX][message][textPadX]
 *
 * - `iconScale`   — scale factor applied to [SYMBOL_PATH].
 * - `iconTextGap` — horizontal space between the icon's visible right edge and
 *                   the label text slot.
 * - `textPadX`    — symmetric horizontal padding on outer edges and around the
 *                   center divider.
 * - `textY`       — optical baseline y matching cap-height vertical center.
 */
export const LAYOUT = {
  sm: {
    height: 20,
    fontSize: 11,
    fontWeight: 600,
    iconScale: 0.203125,
    iconTextGap: 5,
    textPadX: 7.5,
    dividerWidth: 1,
    textY: 14,
  },
  md: {
    height: 24,
    fontSize: 13,
    fontWeight: 600,
    iconScale: 0.25,
    iconTextGap: 6,
    textPadX: 9,
    dividerWidth: 1,
    textY: 16.5,
  },
  lg: {
    height: 32,
    fontSize: 16,
    fontWeight: 600,
    iconScale: 0.34,
    iconTextGap: 8,
    textPadX: 11,
    dividerWidth: 1,
    textY: 21.5,
  },
};
