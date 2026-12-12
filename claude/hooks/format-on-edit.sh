#!/usr/bin/env bash
# Post-edit hook to format code according to ~/.claude/format-config.json
# Called by Claude Code after Edit tool completes

set -euo pipefail

# Ensure common tool paths are available (newest nvm node, if nvm is installed)
NVM_NODE_BIN=$(ls -d "$HOME"/.nvm/versions/node/*/bin 2>/dev/null | sort -V | tail -1 || true)
export PATH="$HOME/.local/bin${NVM_NODE_BIN:+:$NVM_NODE_BIN}:$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

CONFIG_FILE="$HOME/.claude/format-config.json"
LOG_FILE="$HOME/.claude/debug/format-hook.log"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG_FILE"
}

# Ensure log directory exists
mkdir -p "$(dirname "$LOG_FILE")"

# Read file path from stdin. Claude Code posts the hook payload as JSON; for
# Edit/Write the path lives at .tool_input.file_path (top-level .file_path is
# kept as a fallback for manual invocation).
INPUT=$(cat)
FILE_PATH=$(echo "$INPUT" | jq -r '.tool_input.file_path // .file_path // empty' 2>/dev/null)

# Fallback: check if passed as argument
if [[ -z "$FILE_PATH" && $# -gt 0 ]]; then
    FILE_PATH="$1"
fi

if [[ -z "$FILE_PATH" || ! -f "$FILE_PATH" ]]; then
    log "No valid file path provided or file doesn't exist: $FILE_PATH"
    exit 0
fi

# Early exit for unsupported file types (avoids unnecessary config parsing)
# Add new extensions here as formatters are added
SUPPORTED_EXTENSIONS="py|pyi|js|jsx|ts|tsx|mjs|cjs|json|jsonc|rs"
EXT_CHECK="${FILE_PATH##*.}"
if [[ ! "$EXT_CHECK" =~ ^($SUPPORTED_EXTENSIONS)$ ]]; then
    exit 0
fi

log "Processing: $FILE_PATH"

# Read the config once. Every lookup below has a default, so a missing or
# unreadable config formats with those defaults rather than skipping.
CONFIG='{}'
if [[ -f "$CONFIG_FILE" ]] && jq -e . "$CONFIG_FILE" &>/dev/null; then
    CONFIG=$(cat "$CONFIG_FILE")
else
    log "Config file missing or invalid, using defaults: $CONFIG_FILE"
fi

# Check if formatting is enabled globally
ENABLED=$(jq -r '.enabled // true' <<<"$CONFIG")
if [[ "$ENABLED" != "true" ]]; then
    log "Formatting disabled globally"
    exit 0
fi

# Get file extension
EXT=".${FILE_PATH##*.}"
EXT_LOWER=$(echo "$EXT" | tr '[:upper:]' '[:lower:]')

# The repo (or directory) a file lives in. Prettier resolves .prettierignore
# from its working directory, so it runs from here for a repo's ignore file to
# apply.
project_root() {
    git -C "$(dirname "$1")" rev-parse --show-toplevel 2>/dev/null || dirname "$1"
}

# Determine which formatter to use based on extension
format_javascript() {
    local file="$1"
    local config_section="javascript"

    local section_enabled=$(jq -r ".$config_section.enabled // true" <<<"$CONFIG")
    if [[ "$section_enabled" != "true" ]]; then
        log "JavaScript formatting disabled"
        return 0
    fi

    # Build prettier options from config
    local tab_width=$(jq -r ".$config_section.options.tabWidth // 2" <<<"$CONFIG")
    local use_tabs=$(jq -r ".$config_section.options.useTabs // false" <<<"$CONFIG")
    local semi=$(jq -r ".$config_section.options.semi // true" <<<"$CONFIG")
    local single_quote=$(jq -r ".$config_section.options.singleQuote // false" <<<"$CONFIG")
    local trailing_comma=$(jq -r ".$config_section.options.trailingComma // \"es5\"" <<<"$CONFIG")
    local print_width=$(jq -r ".$config_section.options.printWidth // 80" <<<"$CONFIG")

    local prettier_args=(
        "--write"
        "--tab-width" "$tab_width"
        "--print-width" "$print_width"
        "--trailing-comma" "$trailing_comma"
        # A project's own prettier config beats these defaults; without one
        # they apply as before.
        "--config-precedence" "prefer-file"
    )

    [[ "$use_tabs" == "true" ]] && prettier_args+=("--use-tabs")
    [[ "$semi" == "false" ]] && prettier_args+=("--no-semi")
    [[ "$single_quote" == "true" ]] && prettier_args+=("--single-quote")

    # Try to find prettier
    if command -v prettier &>/dev/null; then
        log "Running: prettier ${prettier_args[*]} $file"
        (cd "$(project_root "$file")" && prettier "${prettier_args[@]}" "$file") 2>&1 | while read -r line; do log "prettier: $line"; done
    elif command -v npx &>/dev/null; then
        log "Running: npx prettier ${prettier_args[*]} $file"
        (cd "$(project_root "$file")" && npx --yes prettier "${prettier_args[@]}" "$file") 2>&1 | while read -r line; do log "npx prettier: $line"; done
    else
        log "ERROR: prettier not found and npx not available"
        return 1
    fi
}

format_python() {
    local file="$1"
    local config_section="python"

    local section_enabled=$(jq -r ".$config_section.enabled // true" <<<"$CONFIG")
    if [[ "$section_enabled" != "true" ]]; then
        log "Python formatting disabled"
        return 0
    fi

    local line_length=$(jq -r ".$config_section.options.lineLength // 100" <<<"$CONFIG")
    local indent_width=$(jq -r ".$config_section.options.indentWidth // 4" <<<"$CONFIG")

    local ruff_args=(
        "format"
        "--line-length" "$line_length"
        "--config" "indent-width=$indent_width"
    )

    # Try to find ruff
    if command -v ruff &>/dev/null; then
        log "Running: ruff ${ruff_args[*]} $file"
        ruff "${ruff_args[@]}" "$file" 2>&1 | while read -r line; do log "ruff: $line"; done
    elif command -v uvx &>/dev/null; then
        log "Running: uvx ruff ${ruff_args[*]} $file"
        uvx ruff "${ruff_args[@]}" "$file" 2>&1 | while read -r line; do log "uvx ruff: $line"; done
    elif command -v pipx &>/dev/null; then
        log "Running: pipx run ruff ${ruff_args[*]} $file"
        pipx run ruff "${ruff_args[@]}" "$file" 2>&1 | while read -r line; do log "pipx ruff: $line"; done
    else
        log "ERROR: ruff not found and uvx/pipx not available"
        return 1
    fi
}

format_rust() {
    local file="$1"
    local config_section="rust"

    local section_enabled=$(jq -r ".$config_section.enabled // true" <<<"$CONFIG")
    if [[ "$section_enabled" != "true" ]]; then
        log "Rust formatting disabled"
        return 0
    fi

    local edition=$(jq -r ".$config_section.options.edition // \"2021\"" <<<"$CONFIG")

    local rustfmt_args=("--edition" "$edition")

    if command -v rustfmt &>/dev/null; then
        log "Running: rustfmt ${rustfmt_args[*]} $file"
        rustfmt "${rustfmt_args[@]}" "$file" 2>&1 | while read -r line; do log "rustfmt: $line"; done
    elif [[ -f "$HOME/.cargo/bin/rustfmt" ]]; then
        log "Running: $HOME/.cargo/bin/rustfmt ${rustfmt_args[*]} $file"
        "$HOME/.cargo/bin/rustfmt" "${rustfmt_args[@]}" "$file" 2>&1 | while read -r line; do log "rustfmt: $line"; done
    else
        log "ERROR: rustfmt not found"
        return 1
    fi
}

format_json() {
    local file="$1"
    local config_section="json"

    local section_enabled=$(jq -r ".$config_section.enabled // true" <<<"$CONFIG")
    if [[ "$section_enabled" != "true" ]]; then
        log "JSON formatting disabled"
        return 0
    fi

    local tab_width=$(jq -r ".$config_section.options.tabWidth // 2" <<<"$CONFIG")

    local prettier_args=(
        "--write"
        "--tab-width" "$tab_width"
        "--parser" "json"
        "--config-precedence" "prefer-file"
    )

    if command -v prettier &>/dev/null; then
        log "Running: prettier ${prettier_args[*]} $file"
        (cd "$(project_root "$file")" && prettier "${prettier_args[@]}" "$file") 2>&1 | while read -r line; do log "prettier: $line"; done
    elif command -v npx &>/dev/null; then
        log "Running: npx prettier ${prettier_args[*]} $file"
        (cd "$(project_root "$file")" && npx --yes prettier "${prettier_args[@]}" "$file") 2>&1 | while read -r line; do log "npx prettier: $line"; done
    else
        log "ERROR: prettier not found for JSON formatting"
        return 1
    fi
}

# Check extensions and call appropriate formatter
JS_EXTENSIONS=$(jq -r '.javascript.extensions // [".js", ".jsx", ".ts", ".tsx", ".mjs", ".cjs"] | .[]' <<<"$CONFIG")
PY_EXTENSIONS=$(jq -r '.python.extensions // [".py", ".pyi"] | .[]' <<<"$CONFIG")
JSON_EXTENSIONS=$(jq -r '.json.extensions // [".json", ".jsonc"] | .[]' <<<"$CONFIG")
RUST_EXTENSIONS=$(jq -r '.rust.extensions // [".rs"] | .[]' <<<"$CONFIG")

if echo "$JS_EXTENSIONS" | grep -qx -- "$EXT_LOWER"; then
    format_javascript "$FILE_PATH"
elif echo "$PY_EXTENSIONS" | grep -qx -- "$EXT_LOWER"; then
    format_python "$FILE_PATH"
elif echo "$JSON_EXTENSIONS" | grep -qx -- "$EXT_LOWER"; then
    format_json "$FILE_PATH"
elif echo "$RUST_EXTENSIONS" | grep -qx -- "$EXT_LOWER"; then
    format_rust "$FILE_PATH"
else
    log "No formatter configured for extension: $EXT_LOWER"
fi

log "Completed processing: $FILE_PATH"
exit 0
