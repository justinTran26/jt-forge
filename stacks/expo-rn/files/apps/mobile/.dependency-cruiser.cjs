// jt-forge default layers for an Expo app. Edit the paths to match your folders.
// Layers, from high to low: UI (app/, components/, screens/) -> hooks/ -> services/ -> data (data/, db/, api/, storage/).
// A layer can import a lower layer. A lower layer never imports a higher one.
// UI never imports the data layer directly: it goes through hooks or services.
// Docs: https://github.com/sverweij/dependency-cruiser/blob/main/doc/rules-reference.md
// scripts/verify.d/11-expo-layers.sh adds --ts-config when tsconfig.json exists (path aliases).
const UI = "^(src/)?(app|components|screens)/";
const HOOKS = "^(src/)?hooks/";
const SERVICES = "^(src/)?services/";
const DATA = "^(src/)?(data|db|api|storage)/";

module.exports = {
  forbidden: [
    {
      name: "ui-not-to-data",
      comment: "UI code must not import the data layer. Use a hook or a service.",
      severity: "error",
      from: { path: UI },
      to: { path: DATA },
    },
    {
      name: "lower-not-to-ui",
      comment: "Hooks, services, and data must not import UI code.",
      severity: "error",
      from: { path: [HOOKS, SERVICES, DATA] },
      to: { path: UI },
    },
    {
      name: "data-not-to-services",
      comment: "The data layer must not import services or hooks.",
      severity: "error",
      from: { path: DATA },
      to: { path: [SERVICES, HOOKS] },
    },
    {
      name: "services-not-to-hooks",
      comment: "Services must not import React hooks.",
      severity: "error",
      from: { path: SERVICES },
      to: { path: HOOKS },
    },
    {
      name: "components-not-to-routes",
      comment: "Components must not import Expo Router route files (app/).",
      severity: "error",
      from: { path: "^(src/)?components/" },
      to: { path: "^(src/)?app/" },
    },
    {
      name: "no-circular",
      comment: "Circular imports make code hard to change.",
      severity: "warn",
      from: {},
      to: { circular: true },
    },
  ],
  options: {
    doNotFollow: { path: "node_modules" },
    exclude: { path: "(^|/)(node_modules|\\.expo|dist|build)/" },
  },
};
