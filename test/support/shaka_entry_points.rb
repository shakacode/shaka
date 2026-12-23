# frozen_string_literal: true

require 'pathname'

# Resolves which files a test starting `skills/shaka/scripts/shaka.rb` can actually reach, based on
# the lazy/early subcommands named in that test and its test/ support files. Falls back to the
# entire helper whenever a test exercises help, inline commands (whose argument errors can print
# usage_banner), dynamic dispatch, or names no recognized subcommand.
class ShakaEntryPoints
  SCRIPT = 'skills/shaka/scripts/shaka.rb'
  SUBCOMMANDS = 'skills/shaka/lib/shaka/subcommands.rb'
  BROAD_DISPATCH = /\bSubcommands\b|\busage_banner\b|\busage_lines\b|\bCOMMANDS\b|not-a-command|['"](?:--help|-h)['"]/
  # Any invocation passing a non-literal first argument (including double-quoted interpolation) or
  # zero arguments can reach an arbitrary subcommand, so fall back conservatively to the whole helper.
  COMMAND_PREFIX = /\*(?:SHAKA_COMMAND|COMMAND|installed_helper|shaka_command(?:\([^)]*\))?)/
  DYNAMIC_DISPATCH = /#{COMMAND_PREFIX}(?:\s*,\s*(?:"[^"]*#\{|(?!['"\s]))|\s*\))/
  LITERAL_INVOCATION = /#{COMMAND_PREFIX}\s*,\s*['"]([^'"]+)['"](?:\s*,\s*['"]([^'"]+)['"])?/
  EARLY_DISPATCH = /if ARGV\.first == '([^']+)' && ARGV\[1\] == '([^']+)'\s*\n\s*require_relative\s+'([^']+)'/
  SUBCOMMAND_ENTRY = /^\s*'([a-z][a-z0-9-]*)'\s*=>\s*Subcommands\.(?:lazy|entry)[^\n]*\n\s*require_relative\s+'([^']+)'/
  INLINE_LIST = /^COMMANDS\s*=\s*%w\[([^\]]+)\]/m
  PREAMBLE_END = /^if ARGV\.empty\?/

  def initialize(files, loader)
    @files = files
    @loader = loader
    @parsed = parse_helper
  end

  def reach(test_files)
    return @loader.call(SCRIPT) unless @parsed

    source = combined_source(test_files)
    return @loader.call(SCRIPT) if broad_source?(source)

    matched = matched_targets(source)
    return @loader.call(SCRIPT) if matched.empty?

    expand(matched)
  end

  private

  def parse_helper
    return nil unless @files.file?(SCRIPT) && @files.file?(SUBCOMMANDS)

    script = @files.read(SCRIPT)
    inline_names = script[INLINE_LIST, 1].to_s.split
    return nil if inline_names.empty?

    build_parsed(script, inline_names)
  end

  def build_parsed(script, inline_names)
    preamble = section_requires(script.split(PREAMBLE_END, 2).first.to_s)
    subcommands = parse_subcommands(script, @files.read(SUBCOMMANDS))
    { preamble:, subcommands:, inline_names: }
  end

  def parse_subcommands(script, subcommands)
    table = {}
    subcommands.scan(SUBCOMMAND_ENTRY) { |name, rel| table[name] = resolve(SUBCOMMANDS, rel) }
    script.scan(EARLY_DISPATCH) { |first, second, rel| table["#{first} #{second}"] = resolve(SCRIPT, rel) }
    table
  end

  def section_requires(text)
    text.scan(/^\s*require_relative\s+['"]([^'"]+)['"]/).flatten
        .map { |rel| resolve(SCRIPT, rel) }
        .reject { |path| path == SUBCOMMANDS }
  end

  def resolve(origin, rel)
    path = Pathname.new(File.dirname(origin)).join(rel).cleanpath.to_s
    path.end_with?('.rb') ? path : "#{path}.rb"
  end

  def broad_source?(source)
    source.match?(BROAD_DISPATCH) || source.match?(DYNAMIC_DISPATCH) ||
      unknown_invocation?(source) || @parsed[:inline_names].any? { |name| command_named?(source, name) }
  end

  def unknown_invocation?(source)
    source.scan(LITERAL_INVOCATION).any? do |first, second|
      !@parsed[:subcommands].key?(first) && !(second && @parsed[:subcommands].key?("#{first} #{second}"))
    end
  end

  def combined_source(test_files)
    test_files.select { |file| file.start_with?('test/') && file != 'test/test_helper.rb' && @files.file?(file) }
              .map { |file| @files.read(file) }
              .join("\n")
  end

  def matched_targets(source)
    targets = []
    @parsed[:subcommands].each do |name, target|
      tokens = name.split
      targets << target if tokens.all? { |token| command_named?(source, token) }
    end
    targets.uniq
  end

  def command_named?(source, token)
    escaped = Regexp.escape(token)
    source.match?(/(?:['"]#{escaped}['"]|\bshaka\s+#{escaped}\b|%w\[[^\]]*\b#{escaped}\b)/)
  end

  def expand(targets)
    [SCRIPT, SUBCOMMANDS] | (@parsed[:preamble] + targets).flat_map { |path| @loader.call(path) }
  end
end
