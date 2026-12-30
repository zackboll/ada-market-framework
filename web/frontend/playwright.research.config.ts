// SPDX-License-Identifier: Apache-2.0
import { defineConfig } from '@playwright/test';
import terminal from './playwright.config.ts';

export default defineConfig({ ...terminal, testMatch: ['research.spec.ts', 'research-minute.spec.ts', 'research-comparison.spec.ts'], timeout: 65_000,
  globalTimeout: 1_800_000, retries: 0,
  outputDir: '../../build/research-terminal/browser-results' });