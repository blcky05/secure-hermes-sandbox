#!/bin/sh
FLAG="$HOME/.hermes-init-complete"

if [ -f "$FLAG" ]; then
    echo "hermes persistence already complete, skipping."
    exit 0
fi

if [ -z "$PERSIST_DIR" ]; then
    echo "PERSIST_DIR not set, skipping hermes persistence"
    exit 0
fi

# # If a backup exists, swap ~/.hermes and ~/.hermes-bkp
# if [ -d "$HOME/.hermes-bkp" ]; then
#     echo "Found $HOME/.hermes-bkp, swapping with $HOME/.hermes"
#     if [ -d "$HOME/.hermes" ]; then
#         tmp="$HOME/.hermes-tmp-$$"
#         if mv "$HOME/.hermes" "$tmp" && mv "$HOME/.hermes-bkp" "$HOME/.hermes" && mv "$tmp" "$HOME/.hermes-bkp"; then
#             echo "Swap complete"
#         else
#             echo "ERROR: failed to swap $HOME/.hermes and $HOME/.hermes-bkp" >&2
#             # cleanup if tmp still exists
#             [ -d "$tmp" ] && mv "$tmp" "$HOME/.hermes" 2>/dev/null || true
#             exit 1
#         fi
#     else
#         if mv "$HOME/.hermes-bkp" "$HOME/.hermes"; then
#             echo "Moved $HOME/.hermes-bkp to $HOME/.hermes"
#         else
#             echo "ERROR: failed to move $HOME/.hermes-bkp to $HOME/.hermes" >&2
#             exit 1
#         fi
#     fi
# fi

mkdir -p "$HOME/.hermes"
for item in "$PERSIST_DIR"/*; do
    [ -e "$item" ] || continue
    target="$HOME/.hermes/$(basename "$item")"
    if [ -e "$target" ] || [ -L "$target" ]; then
        echo "WARNING: $target already exists, skipping link for $(basename "$item")"
        continue
    fi
    ln -s "$item" "$target"
done

touch "$FLAG"

# hermes postinstall