# The one home of the perl-tools image that the perlcritic CI job and the
# perltidy pre-commit hook run. Nothing builds this file: each of them reads
# the image reference from the FROM line below and passes it to `docker run`.
#
# It is a Dockerfile only so that Dependabot's `docker` ecosystem can see the
# image, because Dependabot does not read an image named in a workflow's
# `run:` step. Dependabot rewrites both the tag and the digest here.
#
# The operator publishes perl-tools, which carries Perl::Critic. It has
# no :latest tag; the tag is explicit and the digest pins it, so a re-pushed
# tag cannot change what runs. Keep exactly one FROM line.
#
# An image scanner pointed at this file reports a missing USER and a missing
# HEALTHCHECK (Trivy's DS-0002 and DS-0026). Neither applies: no image is
# built from it, so there is nothing for either instruction to configure.
FROM ghcr.io/harleypig/perl-tools:1.0.3@sha256:61ae2f8d0db7a74275b6818c5b010e968c1ce7c1428a088587c6ea960a21e7b7
