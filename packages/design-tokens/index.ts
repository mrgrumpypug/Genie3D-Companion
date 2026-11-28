export interface DesignTokens {
  colors: {
    background: {
      primary: string;
      secondary: string;
      surface: string;
      elevated: string;
      base: string;
      panel: string;
      hub: string;
      glass: string;
      smokedGlass: string;
      hover: string;
      thumbnailBackdrop: string;
      [key: string]: string;
    };
    border: {
      subtle: string;
      focus: string;
      success: string;
      error: string;
      default: string;
      bright: string;
      popup: string;
      omniboxNeutral: string;
      hoverPreview: string;
      [key: string]: string;
    };
    text: {
      primary: string;
      secondary: string;
      muted: string;
      inverse: string;
      dim: string;
      titlebar: string;
      [key: string]: string;
    };
    accent: {
      primary: string;
      primaryHover: string;
      violet: string;
      violetLight: string;
      blueLight: string;
      blueSoft: string;
      gradientStart: string;
      gradientEnd: string;
      [key: string]: string;
    };
    status: {
      online: string;
      offline: string;
      connecting: string;
      error: string;
      [key: string]: string;
    };
    popup: {
      backdrop: string;
      glassTop: string;
      glassBottom: string;
      glassBackground: string;
      glassFilter: string;
      border: string;
      highlight: string;
      shadow: string;
    };
    omnibox: {
      neutralStroke: string;
      ambientStart: string;
      ambientMid: string;
      ambientCyan: string;
      ambientGradient: string;
      sweepHighlight: string;
      sweepViolet: string;
      focusShadow: string;
      glowBlue: string;
      glowViolet: string;
    };
    viewport: {
      bgCenter: string;
      bgEdge: string;
      studioBackground: string;
      gridCell: string;
      gridSection: string;
      floorLight: string;
    };
  };
  typography: {
    fontFamily: string;
    fontMono: string;
    fontSizes: Record<string, string>;
    fontWeights: Record<string, string>;
  };
  radii: Record<string, string>;
  radiiPx: Record<string, number>;
  blur: Record<string, string>;
  motion: {
    transition: string;
    drawerDurationMs: number;
    drawerEasing: string;
  };
  spacing: Record<string, string>;
  layout: {
    drawerWidthPx: number;
    minTouchTargetPx: number;
  };
}

import tokensData from './tokens.json';

export const tokens: DesignTokens = tokensData as DesignTokens;
export default tokens;
