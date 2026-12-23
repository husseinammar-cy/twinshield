#!/bin/bash
# base_hash.sh - print the sha256 of the baseline RULES of one fw namespace.
# Usage: sudo ./scripts/base_hash.sh [fw|twin_fw]      (default: fw)
#   nft -s : stateless  -> no counter values (they change with every packet)
#   nft -t : terse      -> no set elements   (they change with every login)
#   sed    : remove "# count N" comments of dynamic sets (also change with traffic)
# What is left changes ONLY when a rule or a set definition changes.
ip netns exec "${1:-fw}" nft -s -t list table inet lab_base \
    | sed 's/[[:space:]]*# count [0-9]*//' \
    | sha256sum | cut -d' ' -f1
