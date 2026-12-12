// SPDX-License-Identifier: Apache-2.0
import { defineConfig } from '@playwright/test';
import terminal from './playwright.config.ts';

export default defineConfig({ ...terminal, testMatch: 'synchronization.spec.ts', timeout: 60_000,
  outputDir: '../../build/synchronization-terminal/browser-results' });