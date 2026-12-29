// Ratios of logical design pixels. Never derive them from the output DPR,
// the KDE point size, or a font that already inherited an application size.
export const steps = [0.9, 1, 1.1, 1.25, 1.5];

export function normalize(value) {
    return steps.includes(value) ? value : 1;
}

export function pixels(base, scale) {
    const size = Number.isFinite(base) && base > 0 ? base : 13;
    return Math.max(1, Math.min(512, Math.round(size * normalize(scale))));
}
