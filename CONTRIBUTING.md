# Contributing to Revolution III

Thanks for helping improve Revolution III. This project is for authorized personal local research on OpenHarmony.

## Before submitting changes

1. Discuss substantial architecture or product changes in an issue.
2. Keep changes focused and avoid unrelated refactoring.
3. Update `desktop/standalone-launcher/pad_launcher/src/main/ets/pages/EntryView.ets` and its related services, not generated source under `.work/`.
4. Build the standalone launcher HAP and install it into a local OpenHarmony tree before compiling the affected system target.
5. Run `python3 tests/check_project.py -v`.
6. Test runtime behavior on x86_64 or DAYU200/RK3568 when changing mission management, preferences, input handling, or layout.

## Pull requests

- Use a descriptive title and a concise Conventional Commit message where practical.
- Explain the user-visible behavior, affected architecture, and test evidence.
- State explicitly when hardware testing was not available.
- Do not claim that roadmap items are complete unless they are implemented and verified.

## Repository boundaries

Do not commit:

- `.work/`, `.research/`, `dist/`, caches, or generated system images;
- credentials, tokens, signing keys, or personal data;
- proprietary firmware, Smartisan OS code, Android applications, or private Smartisan asset collections;
- copied upstream OpenHarmony source trees instead of patches or focused overlay files.

Brand materials are included only as documented in `NOTICE`. Contributions do not grant additional rights to those materials.

## Security reports

Report vulnerabilities privately to the maintainer. Include reproduction steps and affected targets, but do not publish credentials, exploit payloads, or another person's data.
