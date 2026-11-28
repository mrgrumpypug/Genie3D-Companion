export function renderOmniboxBorder(idPrefix = 'pwa-omnibox'): string {
  const safeId = idPrefix.replace(/[^a-zA-Z0-9_-]/g, '');
  return [true, false]
    .map(halo => {
      const maskId = `${safeId}-${halo ? 'halo' : 'line'}`;
      const svgClass = halo ? 'omnibox-border-halo' : 'omnibox-border';
      const rectAttrs =
        'x="0.75" y="0.75" rx="21.25" ry="21.25" fill="none" stroke-width="1.5" style="width: calc(100% - 1.5px); height: calc(100% - 1.5px);"';
      return `<svg class="${svgClass}" aria-hidden="true" focusable="false">
        <defs>
          <mask id="${maskId}" maskUnits="userSpaceOnUse" x="0" y="0" width="100%" height="100%" style="mask-type: alpha">
            <rect ${rectAttrs} stroke="white" />
          </mask>
        </defs>
        ${!halo ? `<rect ${rectAttrs} class="omnibox-border-neutral" />` : ''}
        <foreignObject x="0" y="0" width="100%" height="100%" mask="url(#${maskId})">
          ${!halo ? '<div class="omnibox-border-ambient"></div>' : ''}
          <div class="omnibox-border-sweep"></div>
        </foreignObject>
      </svg>`;
    })
    .join('');
}
