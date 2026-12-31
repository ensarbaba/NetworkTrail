# Releases

A push or a merge to the `release` branch starts [the release workflow](../.github/workflows/release.yml):

1. It asks Apple if the account and the key are valid.
2. It runs the tests.
3. It builds the app and signs it.
4. Apple notarizes the app and the DMG.
5. It publishes a GitHub release with the DMG and makes the tag. The tag is also the version of the Swift package.

If a step fails, the workflow publishes nothing and makes no tag. Correct the problem and push again.

## Make a release

```bash
git push NetworkTrail main:release
```

## Version

`MARKETING_VERSION` in the Mac project has the first two numbers, for example `1.0`. The workflow adds the next free number: `1.0.0`, `1.0.1`, `1.0.2`. For a larger release, change `1.0` to `1.1` on `main`.

The build number is the number of the workflow run.

## Set up the repository one time

1. In the settings of the repository, make the environment `release`. Permit only the `release` branch.
2. Add these secrets to the environment:

   | Secret | Value |
   |---|---|
   | `DEVELOPER_ID_P12` | The Developer ID Application certificate with its key, as a `.p12` file in base64 |
   | `DEVELOPER_ID_PASSWORD` | The password of the `.p12` file |
   | `ASC_API_KEY` | The text of the App Store Connect API key (`.p8` file), with the BEGIN and END lines |
   | `ASC_KEY_ID` | The ID of that key |
   | `ASC_ISSUER_ID` | The issuer ID of that key |

   To copy the `.p12` file as base64, run `base64 -i Certificate.p12 | pbcopy`.

## Crash logs

Each release has the file `NetworkTrail.dSYM.zip`. It changes the addresses in a crash log of that release into function names.
