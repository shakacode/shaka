# frozen_string_literal: true

# A stand-in `opencode` for review tests. Its directory, FAKE_OPENCODE_DIR, holds events.jsonl to print for
# `run`, exit_code, and export.json for the usage export; REVIEW_TRACE, when set, records how `run` launched.
require 'json'

directory = ENV.fetch('FAKE_OPENCODE_DIR')
if ARGV == ['--version']
  puts 'opencode v2.1.0'
  exit 0
end
if ARGV.first(2) == %w[api get]
  exit 1 unless ARGV[2].end_with?('/export')
  print File.read(File.join(directory, 'export.json'))
  exit 0
end

prompt = $stdin.read
config = JSON.parse(ENV.fetch('OPENCODE_CONFIG_CONTENT', '{}'))
export = config.dig('permission', 'external_directory')&.keys&.find { it != '*' }&.delete_suffix('/**')
if ENV['REVIEW_TRACE']
  env = ENV.to_h.select { |key, _| key.start_with?('OPENCODE_', 'XDG_') }.except('OPENCODE_CONFIG_CONTENT')
  files = export && Dir.exist?(export) ? Dir.children(export).sort : []
  File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate(args: ARGV, prompt:, cwd: Dir.pwd, config:, files:, env:))
end
print File.read(File.join(directory, 'events.jsonl'))
exit File.read(File.join(directory, 'exit_code')).to_i
