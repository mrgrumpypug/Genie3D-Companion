import tokens from '../../../../packages/design-tokens/tokens.json';

function kebab(key: string): string {
  return key.replace(/([a-z0-9])([A-Z])/g, '$1-$2').toLowerCase();
}

export function applyDesignTokens(root: HTMLElement = document.documentElement): void {
  const css = root.style;

  for (const [key, value] of Object.entries(tokens.colors.background)) {
    css.setProperty(`--bg-${kebab(key)}`, value);
  }
  for (const [key, value] of Object.entries(tokens.colors.border)) {
    css.setProperty(`--border-${kebab(key)}`, value);
  }
  for (const [key, value] of Object.entries(tokens.colors.text)) {
    css.setProperty(`--text-${kebab(key)}`, value);
  }
  for (const [key, value] of Object.entries(tokens.colors.accent)) {
    css.setProperty(`--accent-${kebab(key)}`, value);
  }
  for (const [key, value] of Object.entries(tokens.colors.status)) {
    css.setProperty(`--status-${kebab(key)}`, value);
  }
  for (const [key, value] of Object.entries(tokens.colors.popup)) {
    css.setProperty(`--popup-${kebab(key)}`, value);
  }
  for (const [key, value] of Object.entries(tokens.colors.omnibox)) {
    css.setProperty(`--omnibox-${kebab(key)}`, value);
  }
  for (const [key, value] of Object.entries(tokens.colors.viewport)) {
    css.setProperty(`--viewport-${kebab(key)}`, value);
  }

  css.setProperty('--font-main', tokens.typography.fontFamily);
  css.setProperty('--font-mono', tokens.typography.fontMono);
  for (const [key, value] of Object.entries(tokens.radii)) {
    css.setProperty(`--radius-${kebab(key)}`, value);
  }
  for (const [key, value] of Object.entries(tokens.blur)) {
    css.setProperty(`--blur-${kebab(key)}`, value);
  }
  css.setProperty('--transition-base', tokens.motion.transition);
  css.setProperty('--drawer-duration', `${tokens.motion.drawerDurationMs}ms`);
  css.setProperty('--drawer-easing', tokens.motion.drawerEasing);
  css.setProperty('--drawer-width', `${tokens.layout.drawerWidthPx}px`);
  css.setProperty('--min-touch-target', `${tokens.layout.minTouchTargetPx}px`);
}
