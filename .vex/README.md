# VEX scope and UBI 10 Java review

VEX statements describe Telicent's assessed usage, not a universal assertion that
an installed package is patched or safe for every downstream application. Keep
existing product identities when adding newly reviewed versions. Record a separate
statement when the evidence or status differs.

`grype-with-vex.sh` passes these documents to Grype's native `--vex` processor.
It must not convert statements into CVE-wide ignore rules. Package name, version,
architecture and distribution qualifiers restrict the reviewed product identity.
A scan may report more findings when an older VEX identity does not match the
actual installed package; review that mismatch rather than widening the rule.

## Review on 2026-12-11

Reviewed the local `telicent-java21:latest` image (UBI 10.3, ARM64), using Syft
package identities and Grype 0.112.0. The Syft image manifest digest was
`sha256:169854506b084fc85081708700247af105e83696bb295be3a9d7daef1806287c`.
This is a local image identity, not a claim about a published registry digest.

| CVE | Reviewed package | UBI 10 decision |
| --- | --- | --- |
| CVE-2025-60753 | bsdtar and libarchive 3.7.7-11.el10_2 | `not_affected` for assessed Telicent Java usage: installer arguments do not contain attacker-controlled `-s` substitutions. |
| CVE-2025-68972 | gnupg2 2.4.5-5.el10 | `not_affected` for assessed Telicent Java usage: installer verifies a detached signature with both signature and archive arguments, not a cleartext-signed message. |
| CVE-2026-88647 | gnutls 3.8.10-5.el10_2 | `under_investigation`; not suppressed. |
| CVE-2026-88648 | gnutls 3.8.10-5.el10_2 | `under_investigation`; not suppressed. |

The archive arguments and detached-signature verification are in
[`jdk-download`](../modules/jdk/jdk-base/base/scripts/jdk-download). The
[libarchive advisory](https://access.redhat.com/security/cve/cve-2025-60753)
describes the substitution-rule prerequisite. The
[GnuPG advisory](https://access.redhat.com/security/cve/cve-2025-68972) and
[upstream explanation](https://gnupg.org/blog/20251226-cleartext-signatures.html)
distinguish cleartext signatures from detached-signature verification.

For GnuTLS, `ldd /usr/bin/dirmngr` in the reviewed image resolves
`libgnutls.so.30`. GnuPG invokes dirmngr for key retrieval. Java using JSSE and
curl using OpenSSL therefore do not prove the absence of all GnuTLS certificate
validation paths in this base image. The
[hostname-verification advisory](https://access.redhat.com/security/cve/cve-2026-88647)
and [certificate-constraints advisory](https://access.redhat.com/security/cve/cve-2026-88648)
require further transport and trust-path review before a UBI 10 `not_affected`
assertion is justified.

All original UBI 9 statements and products remain unchanged. New UBI 10 products
use the exact ARM64 PURLs observed in the Syft SBOM, including `distro=rhel-10.3`
and source-RPM qualifiers. AMD64 was not assessed and is not added by inference.
Reassess downstream applications that expose bsdtar substitution rules,
cleartext-signature processing, or GnuTLS-based TLS clients.

## Validation

Run the wrapper argument and failure-handling tests without Docker or a database:

```bash
bash tests/test_grype_with_vex.sh
```

For the optional real-Grype scope regression check, first generate a Syft JSON
SBOM of the reviewed ARM64 UBI 10 Java image. With a populated Grype database:

```bash
syft docker:telicent-java21:latest -o syft-json=/tmp/java.sbom.json
bash tests/test_grype_vex_scope.sh /tmp/java.sbom.json
```

The integration check verifies that the reviewed package identity suppresses its
CVE, while a different package, version, architecture or distribution does not.
