---
name: module-ui
description: Use when you build or change UI components, styles, layouts, forms, or motion. Rules for states, motion, and accessibility.
---

Load when: you build or change UI components, styles, layouts, forms, or motion.

Tags: [SENSOR: check] means a tool checks the rule. [GUIDE] means only this text does.

1. Use design tokens. No raw hex colors or magic pixel values in components. [GUIDE] (Add a lint rule if the project has one.)
2. Each async view shows loading, empty, error (with a way to recover), and normal states. [GUIDE]
3. Actions used many times a day (tabs, shortcuts, command menus) get no animation. Other transitions take less than 300 ms. Use ease-out for entrances. Exits are faster than entrances. [GUIDE]
4. Never block paste. Keep the submit button on until the submit starts. On an error, move focus to the first bad field. [GUIDE]
5. Each control has an accessible label and role. Test keyboard and screen reader use. [GUIDE] Web: `eslint-plugin-jsx-a11y`. React Native: the accessibility props of each component.
6. Do not say UI work is done from the code alone. Run the app. Check a small and a large screen. Check that the console has no errors. [GUIDE]

Sources: React Native accessibility, https://reactnative.dev/docs/accessibility. WCAG 2.2, https://www.w3.org/TR/WCAG22/. eslint-plugin-jsx-a11y, https://github.com/jsx-eslint/eslint-plugin-jsx-a11y.
