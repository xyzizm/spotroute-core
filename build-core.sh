#!/bin/zsh
# Open core build (no Pro/ folder needed): build/v015-core/SpotRoute.app
SPOTROUTE_EDITION=core exec "${0:A:h}/scripts/build.sh" "$@"
