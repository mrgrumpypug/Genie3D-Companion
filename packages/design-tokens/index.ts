export interface DesignTokens {
  colors: {
    background: {
      primary: string;
      secondary: string;
      surface: string;
      elevated: string;
    };
    border: {
      subtle: string;
      focus: string;
      success: string;
      error: string;
    };
    text: {
      primary: string;
      secondary: string;
      muted: string;
      inverse: string;
    };
    accent: {
      primary: string;
      primaryHover: string;
      violet: string;
      gradientStart: string;
      gradientEnd: string;
    };
    status: {
      online: string;
      offline: string;
      connecting: string;
      error: string;
    };
  };
  typography: {
    fontFamily: string;
    fontSizes: Record<string, string>;
    fontWeights: Record<string, string>;
  };
  radii: Record<string, string>;
  spacing: Record<string, string>;
}

import tokensData from './tokens.json';

export const tokens: DesignTokens = tokensData as DesignTokens;
export default tokens;
