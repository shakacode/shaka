# frozen_string_literal: true

module Shaka
  module Install
    # Where the official installation keeps its links and record. Every helper call reads these
    # at startup, so this file loads nothing else.
    module Locations
      HOSTS = { 'codex' => '.agents/skills', 'claude' => '.claude/skills', 'cursor' => '.cursor/skills',
                'opencode' => '.config/opencode/skills', 'copilot' => '.copilot/skills',
                'antigravity' => '.agents/skills' }.freeze
      RECORD = 'shaka-install.json'
      # A replaced record is renamed RETIRED<UTC stamp>.json beside it, never deleted.
      RETIRED = 'shaka-install.retired-'
      # The stamp as install --status prints it for a shell; repair fills it in itself.
      RETIRED_STAMP = '$(date -u +%Y%m%dT%H%M%SZ)'
      # The default source checkout, under HOME. HOME/.agents holds settings and never a checkout.
      SOURCE = '.local/share/shaka/source'
      SETTINGS = '.agents'
    end
  end
end
