// SPDX-License-Identifier: Apache-2.0
import { defineConfig } from '@playwright/test';
import terminal from './playwright.config.ts';

export default defineConfig({ ...terminal, testMatch: 'collection.spec.ts', timeout: 60_000,
  outputDir: '../../build/collection-terminal/browser-results' });