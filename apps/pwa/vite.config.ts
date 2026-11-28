import { defineConfig } from 'vite';

export default defineConfig({
  base: process.env.VITE_BASE_PATH || './',
  resolve: {
    alias: [
      { find: /^three$/, replacement: 'three/src/Three.js' },
    ],
  },
  build: {
    outDir: 'dist',
    sourcemap: false,
    chunkSizeWarningLimit: 800,
    rollupOptions: {
      output: {
        manualChunks(id) {
          const normalized = id.replace(/\\/g, '/');
          if (normalized.includes('/node_modules/three/examples/jsm/')) {
            return 'three-addons';
          }
          if (normalized.includes('/node_modules/three/') && normalized.endsWith('.glsl.js')) {
            return 'three-glsl';
          }
          if (
            normalized.includes('/node_modules/three/src/math/') ||
            normalized.endsWith('/node_modules/three/src/constants.js') ||
            normalized.endsWith('/node_modules/three/src/utils.js')
          ) {
            return 'three-math';
          }
          if (
            normalized.includes('/node_modules/three/src/loaders/') ||
            normalized.includes('/node_modules/three/src/animation/') ||
            normalized.includes('/node_modules/three/src/audio/') ||
            normalized.includes('/node_modules/three/src/helpers/') ||
            normalized.endsWith('/node_modules/three/src/Three.js') ||
            normalized.endsWith('/node_modules/three/src/Three.Core.js') ||
            normalized.endsWith('/node_modules/three/src/Three.Legacy.js')
          ) {
            return 'three-top';
          }
          if (normalized.includes('/node_modules/three/')) {
            return 'three-core';
          }
          return undefined;
        },
      },
    },
  },
  server: {
    port: 5173,
    host: true,
  },
});
