# shellcheck shell=bash
# The stand-ins an installer is given beside the tools of test/lib/in-shell.sh.
# install-core-harness-spec holds an install with these to one with every real tool.

# Every archive here is as one signed ad hoc, which names no authority.
codesign() { case " $* " in *" -dv "*) echo "Signature=adhoc" >&2 ;; esac; }

# The spec's own lsregister, in a shell of its own since it ends with exit.
# shellcheck source=/dev/null disable=SC2154
lsregister() (. "$ins_fakes/lsregister")
