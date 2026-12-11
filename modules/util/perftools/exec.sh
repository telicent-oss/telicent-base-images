#!/bin/bash
set -euo pipefail

. /etc/os-release
UBI_MAJOR="${VERSION_ID%%.*}"

if microdnf --enablerepo=ubi-${UBI_MAJOR}-appstream-rpms install -y sysstat; then
  :
else
  echo "WARN: sysstat not available; enable ubi-${UBI_MAJOR}-appstream-rpms or install on the host." >&2
fi

if microdnf --enablerepo=ubi-${UBI_MAJOR}-codeready-builder-rpms install -y kernel-tools; then
  :
else
  echo "WARN: kernel-tools (perf) not available; enable ubi-${UBI_MAJOR}-codeready-builder-rpms or use host perf." >&2
fi

microdnf clean all
