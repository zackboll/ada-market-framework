// SPDX-License-Identifier: Apache-2.0
import { defineConfig } from '@playwright/test';

export default defineConfig({
  testDir: './tests/browser',
  testMatch: 'terminal.spec.ts',
  outputDir: '../../build/terminal/browser-results',
  timeout: 30_000,
  globalTimeout: 180_000,
  expect: { timeout: 5_000 },
  workers: 1,
  use: { viewport: { width: 1320, height: 940 }, timezoneId: 'America/Los_Angeles', serviceWorkers: 'block' },
  projects: [
    { name: 'chromium', use: { browserName: 'chromium' } },
    ...(process.env.TEST_FIREFOX === '1' ? [{ name: 'firefox', use: { browserName: 'firefox' as const } }] : []),
  ],
});