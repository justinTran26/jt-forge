// Conventional Commits check: type(scope): subject. Used by the pre-commit commit-msg hook and by CI.
// Docs: https://commitlint.js.org/reference/configuration.html
//       https://www.conventionalcommits.org/en/v1.0.0/
export default { extends: ["@commitlint/config-conventional"] };
