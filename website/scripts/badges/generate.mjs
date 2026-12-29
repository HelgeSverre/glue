#!/usr/bin/env node
/**
 * Badge generator - creates SVG and PNG badges in multiple sizes.
 * @module badges/generate
 */

import { existsSync } from "node:fs";
import { writeFile, mkdir } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { Resvg } from "@resvg/resvg-js";

import {
  COLORS,
  SYMBOL_PATH,
  SYMBOL_VIEWBOX,
  FONT_FAMILY,
  LAYOUT,
} from "./design-tokens.mjs";
import { BADGE_CONFIGS, STYLES } from "./badge-config.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const WEBSITE_ROOT = path.resolve(HERE, "..", "..");
const PUBLIC_DIR = path.join(WEBSITE_ROOT, "public");
const BADGES_DIR = path.join(PUBLIC_DIR, "badges");

/**
 * Escape XML special characters.
 * @param {string} str
 * @returns {string}
 */
function esc(str) {
  return String(str)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

/**
 * Fallback proportional advance widths (fraction of fontSize) calibrated for
 * Inter / SF Pro SemiBold, used only if Resvg runs in a fontless environment.
 */
const FALLBACK_ADVANCE = {
  " ": 0.27,
  "-": 0.41,
  ".": 0.28,
  i: 0.26,
  l: 0.26,
  j: 0.27,
  t: 0.37,
  f: 0.37,
  r: 0.38,
  I: 0.28,
  s: 0.52,
  c: 0.54,
  z: 0.52,
  v: 0.55,
  x: 0.54,
  y: 0.55,
  k: 0.55,
  a: 0.56,
  e: 0.57,
  o: 0.59,
  u: 0.59,
  n: 0.59,
  h: 0.59,
  b: 0.61,
  d: 0.61,
  p: 0.61,
  q: 0.61,
  g: 0.60,
  w: 0.80,
  m: 0.87,
  G: 0.74,
};

/**
 * Resolve a single fast local sans-serif font for Resvg so we don't rescan the
 * entire OS font catalog (hundreds of fonts) on every badge render. Falls back
 * to `loadSystemFonts: true` if none of the standard system fonts are present.
 */
const CANDIDATE_FONTS = [
  { path: "/System/Library/Fonts/HelveticaNeue.ttc", family: "Helvetica Neue" },
  { path: "/System/Library/Fonts/Helvetica.ttc", family: "Helvetica" },
  {
    path: "/usr/share/fonts/truetype/inter/Inter-SemiBold.ttf",
    family: "Inter",
  },
  {
    path: "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
    family: "Liberation Sans",
  },
  {
    path: "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    family: "DejaVu Sans",
  },
  {
    path: "/usr/share/fonts/dejavu/DejaVuSans-Bold.ttf",
    family: "DejaVu Sans",
  },
];

function resolveResvgFontOptions() {
  for (const candidate of CANDIDATE_FONTS) {
    if (existsSync(candidate.path)) {
      return {
        fontFiles: [candidate.path],
        loadSystemFonts: false,
        defaultFontFamily: candidate.family,
      };
    }
  }
  return { loadSystemFonts: true };
}

const RESVG_FONT = resolveResvgFontOptions();

/**
 * Scale factor aligning Resvg's tight ink bbox with real browser advance width
 * (Inter / SF Pro / Segoe UI sidebearings). Calibrated across all badge labels
 * to stay within ±1px of Chromium `getComputedTextLength()`.
 */
const BROWSER_ADVANCE_SCALE = 1.04;

/** @type {Map<string, number>} */
const widthCache = new Map();

/**
 * Measure the true proportional width of `text` at the given layout's font
 * metrics using Resvg's glyph layout engine (with a proportional per-character
 * fallback for fontless CI containers).
 *
 * @param {string} text
 * @param {object} layout
 * @returns {number}
 */
function measureTextWidth(text, layout) {
  const key = `${layout.fontSize}:${layout.fontWeight}:${text}`;
  const cached = widthCache.get(key);
  if (cached !== undefined) return cached;

  let width;
  try {
    const probeFamily = RESVG_FONT.defaultFontFamily || FONT_FAMILY;
    const probe = `<svg xmlns="http://www.w3.org/2000/svg" width="800" height="80"><text x="10" y="50" font-family="${probeFamily}" font-size="${layout.fontSize}" font-weight="${layout.fontWeight}">${esc(text)}</text></svg>`;
    const bbox = new Resvg(probe, { font: RESVG_FONT }).getBBox();
    if (bbox && bbox.width > 0) {
      width = bbox.width * BROWSER_ADVANCE_SCALE;
    }
  } catch {
    // Fall through to proportional character table below.
  }

  if (width === undefined) {
    let units = 0;
    for (const ch of text) {
      units += FALLBACK_ADVANCE[ch] ?? (/[A-Z]/.test(ch) ? 0.68 : 0.58);
    }
    width = units * layout.fontSize;
  }

  widthCache.set(key, width);
  return width;
}

/**
 * Round to 1 decimal place for crisp, compact SVG coordinates.
 * @param {number} n
 * @returns {number}
 */
function r1(n) {
  return Math.round(n * 10) / 10;
}

/**
 * Derives symmetric badge geometry from true proportional glyph widths:
 *
 *   [textPadX][icon][iconTextGap][label][textPadX] | [textPadX][message][textPadX]
 *
 * Both label and message are anchored with `text-anchor="middle"` inside their
 * respective padded slots, so even slight OS font differences stay centered
 * with equal left/right margins.
 */
function deriveGeometry(layout, label, message, showIcon) {
  const pad = layout.textPadX;
  const iconVisualWidth = SYMBOL_VIEWBOX.width * layout.iconScale;
  const iconVisualHeight = SYMBOL_VIEWBOX.height * layout.iconScale;

  // Place the icon's visible left edge at exact `pad` and vertically center it.
  const iconTranslateX = r1(pad - SYMBOL_VIEWBOX.xMin * layout.iconScale);
  const iconTranslateY = r1(
    (layout.height - iconVisualHeight) / 2 -
      SYMBOL_VIEWBOX.yMin * layout.iconScale,
  );
  const iconVisualRight = pad + iconVisualWidth;

  const labelSlotLeft = showIcon ? iconVisualRight + layout.iconTextGap : pad;
  const labelTextWidth = measureTextWidth(label, layout);
  const labelWidth = Math.ceil(labelSlotLeft + labelTextWidth + pad);
  const labelTextCenterX = r1((labelSlotLeft + (labelWidth - pad)) / 2);

  const messageTextWidth = measureTextWidth(message, layout);
  const messageWidth = Math.ceil(pad + messageTextWidth + pad);
  const messageTextCenterX = r1(labelWidth + messageWidth / 2);

  return {
    iconTranslateX,
    iconTranslateY,
    labelTextCenterX,
    labelWidth,
    messageTextCenterX,
    messageWidth,
  };
}

/**
 * Generate a badge SVG plus the dimensions it was sized at — returning
 * both lets the manifest record real `width`/`height` without
 * re-parsing the SVG string we just produced.
 */
function generateSvg(
  {
    label,
    message,
    labelBg,
    messageBg,
    labelColor,
    messageColor,
    iconColor,
    showIcon = true,
  },
  style,
  cornerRadius = 0,
) {
  const layout = LAYOUT[style];
  const {
    iconTranslateX,
    iconTranslateY,
    labelTextCenterX,
    labelWidth,
    messageTextCenterX,
    messageWidth,
  } = deriveGeometry(layout, label, message, showIcon);
  const width = labelWidth + messageWidth;
  const height = layout.height;

  // Keep the drop visible on dark monochrome badges where messageBg is #222326.
  const resolvedIconColor =
    iconColor ||
    (labelBg === COLORS.surface && messageBg === COLORS.divider
      ? COLORS.accent
      : messageBg);

  const iconGroup = showIcon
    ? `<g transform="translate(${iconTranslateX} ${iconTranslateY}) scale(${layout.iconScale})">
      <path d="${SYMBOL_PATH}" fill="${resolvedIconColor}"/>
    </g>`
    : "";

  const textAttrs = (cx, fill) =>
    `x="${cx}" y="${layout.textY}" text-anchor="middle" fill="${fill}" font-family="${FONT_FAMILY}" font-size="${layout.fontSize}" font-weight="${layout.fontWeight}" text-rendering="geometricPrecision"`;

  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" role="img" aria-label="Glue: ${esc(label)} ${esc(message)}">
  <title>Glue: ${esc(label)} ${esc(message)}</title>
  <defs>
    <clipPath id="r">
      <rect width="${width}" height="${height}" rx="${cornerRadius}" fill="#fff"/>
    </clipPath>
  </defs>
  <g clip-path="url(#r)">
    <rect width="${labelWidth}" height="${height}" fill="${labelBg}"/>
    <rect x="${labelWidth}" width="${messageWidth}" height="${height}" fill="${messageBg}"/>
    <rect x="${labelWidth}" width="${layout.dividerWidth}" height="${height}" fill="${COLORS.divider}" opacity="0.65"/>
    ${iconGroup}
    <text ${textAttrs(labelTextCenterX, labelColor || COLORS.text)}>${esc(label)}</text>
    <text ${textAttrs(messageTextCenterX, messageColor || COLORS.surface)}>${esc(message)}</text>
  </g>
</svg>`;

  return { svg, width, height };
}

/**
 * Generate PNG buffer from SVG string.
 * @param {string} svg
 * @returns {Promise<Buffer>}
 */
async function renderPng(svg) {
  const resvg = new Resvg(svg, { font: RESVG_FONT });
  return resvg.render().asPng();
}

const VARIANTS = [
  { name: "square", cornerRadius: 0, filenameSuffix: "" },
  { name: "rounded", cornerRadius: 4, filenameSuffix: "-rounded" },
];

function filenameFor(
  { label, message, labelBg, messageBg },
  style,
  variantSuffix = "",
) {
  const labelClean = label.replace(/\s+/g, "-").toLowerCase();
  const labelPrefix =
    labelClean === "glue"
      ? ""
      : labelClean.startsWith("glue-")
        ? labelClean.slice(5) + "-"
        : labelClean + "-";

  const msgClean = message.replace(/\s+/g, "-").toLowerCase();
  const labelBgSafe = labelBg.replace("#", "").toLowerCase();
  const msgBgSafe = messageBg.replace("#", "").toLowerCase();

  return `glue-${labelPrefix}${msgClean}-${style}${variantSuffix}-${labelBgSafe}-${msgBgSafe}`;
}

async function buildBadge(config, style, variant) {
  const fileBase = filenameFor(config, style, variant.filenameSuffix);
  const { svg, width, height } = generateSvg(
    config,
    style,
    variant.cornerRadius,
  );

  await writeFile(path.join(BADGES_DIR, `${fileBase}.svg`), svg, "utf-8");
  await writeFile(
    path.join(BADGES_DIR, `${fileBase}.png`),
    await renderPng(svg),
  );

  return {
    id: fileBase,
    file: `${fileBase}.svg`,
    pngFile: `${fileBase}.png`,
    label: config.label,
    message: config.message,
    labelBg: config.labelBg,
    messageBg: config.messageBg,
    labelColor: config.labelColor || COLORS.text,
    messageColor: config.messageColor || COLORS.surface,
    category: config.category,
    style,
    variant: variant.name,
    cornerRadius: variant.cornerRadius,
    width,
    height,
  };
}

async function main() {
  await mkdir(BADGES_DIR, { recursive: true });
  console.log("Generating badges...");

  const jsonBadges = [];
  for (const config of BADGE_CONFIGS) {
    for (const style of STYLES) {
      for (const variant of VARIANTS) {
        const entry = await buildBadge(config, style, variant);
        jsonBadges.push(entry);
      }
    }
  }

  await writeFile(
    path.join(BADGES_DIR, "badges.json"),
    JSON.stringify(jsonBadges, null, 2),
    "utf-8",
  );
  console.log(
    `✓ generated ${jsonBadges.length} badges (${jsonBadges.length * 2} files) in public/badges/`,
  );
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
