// SPDX-License-Identifier: Apache-2.0
import { defineConfig } from 'vite';

export default defineConfig(({ mode }) => ({
  publicDir: false,
  // Explicit, same-origin routes. The embedder rejects additional build output.
  build: {
    outDir: mode === 'collection' ? '../../build/collection-terminal/dist'
      : mode === 'history' ? '../../build/history-terminal/dist' : '../../build/terminal/dist',
    emptyOutDir: true,
    sourcemap: false,
    modulePreload: false,
    assetsInlineLimit: 0,
    rollupOptions: {
      input: mode === 'history' || mode === 'collection' ? 'history.html' : 'index.html',
      output: {
        entryFileNames: 'charts-assets/terminal.js',
        assetFileNames: 'charts-assets/terminal[extname]',
      },
    },
  },
}));