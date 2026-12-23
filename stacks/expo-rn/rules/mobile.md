---
description: Expo and React Native conventions
globs: apps/mobile/**/*.ts,apps/mobile/**/*.tsx
alwaysApply: false
---

- Use TypeScript strict mode. Use "any" only with a comment that says why.
- Use function components and hooks.
- Use Expo Router for navigation. Put screens in the app/ folder. Do not add a second navigation system.
- Never put a secret in an EXPO_PUBLIC_ variable. Those values ship in the app.
- Store tokens and other secrets with expo-secure-store. Do not use AsyncStorage for them.
- Use fontVariant: ['tabular-nums'] for money and counters.
- Read the Expo SDK docs for the installed SDK version before you add a native module. Install it with "npx expo install" so the version matches the SDK.
