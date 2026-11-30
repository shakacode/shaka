# frozen_string_literal: true

require 'json'
require 'optparse'
require_relative 'antigravity_towers/actions'
require_relative 'antigravity_towers/client'
require_relative 'antigravity_towers/transcript'

module Shaka
  # CLI entry point for Antigravity 2.0 Control Tower operations over local ConversationService and transcripts.
  module AntigravityTowers
    COMMANDS = %w[get list stamp create transcript].freeze

    def self.run(argv, env: ENV, stdout: $stdout)
      result = execute(argv.dup, env:)
      stdout.puts(JSON.generate(result))
      result['status'] == 'ok' ? 0 : 1
    end

    def self.execute(argv, env:)
      dispatch(argv, env:)
    rescue OptionParser::ParseError, ArgumentError
      { 'status' => 'error', 'reason' => 'invalid_arguments' }
    rescue SystemCallError, IOError
      { 'status' => 'error', 'reason' => 'file_unreadable' }
    rescue Client::Failure => e
      { 'status' => 'error', 'reason' => e.message }
    end

    def self.dispatch(argv, env:)
      command = argv.shift
      raise OptionParser::ParseError, 'unknown command' unless COMMANDS.include?(command)

      return run_transcript(argv, env:) if command == 'transcript'

      send("run_#{command}", Actions.new(Client.from_env(env)), argv)
    end

    def self.run_get(actions, argv)
      options = { id: nil }
      parse_exact(argv) { |parser| parser.on('--id ID') { |value| options[:id] = value } }
      actions.get(id: options[:id])
    end

    def self.run_list(actions, argv)
      options = { project_id: nil, tag: nil }
      parse_exact(argv) do |parser|
        parser.on('--project-id ID') { |value| options[:project_id] = value }
        parser.on('--tag TAG') { |value| options[:tag] = value }
      end
      actions.list(project_id: options[:project_id], tag: options[:tag])
    end

    def self.run_stamp(actions, argv)
      options = { title_file: nil, pin: false, tags: [] }
      parse_exact(argv) do |parser|
        parser.on('--title-file PATH') { |value| options[:title_file] = value }
        parser.on('--pin') { options[:pin] = true }
        parser.on('--tag TAG') { |value| options[:tags] << value }
      end
      raise OptionParser::ParseError, 'missing title file' unless options[:title_file]

      actions.stamp(title: read_line_file(options[:title_file]), pin: options[:pin], tags: options[:tags])
    end

    def self.run_create(actions, argv)
      options = parse_create_options(argv)
      title = options[:title_file] ? read_line_file(options[:title_file]) : nil
      actions.create(prompt: read_text_file(options[:prompt_file]), title:, project_id: options[:project_id],
                     tags: options[:tags], model: options[:model])
    end

    def self.parse_create_options(argv)
      options = { prompt_file: nil, title_file: nil, project_id: nil, tags: [], model: nil }
      parse_exact(argv) do |parser|
        %i[prompt_file title_file project_id model].each do |key|
          parser.on("--#{key.to_s.tr('_', '-')} VALUE") { |value| options[key] = value }
        end
        parser.on('--tag TAG') { |value| options[:tags] << value }
      end
      raise OptionParser::ParseError, 'missing prompt file' unless options[:prompt_file]

      options
    end

    def self.run_transcript(argv, env:)
      options = { id: nil }
      parse_exact(argv) { |parser| parser.on('--id ID') { |value| options[:id] = value } }
      id = options[:id] || env['ANTIGRAVITY_CONVERSATION_ID'].to_s.strip
      raise OptionParser::ParseError, 'missing id' if id.empty?

      Transcript.from_env(env).read(id)
    end

    def self.parse_exact(argv, &)
      remaining = OptionParser.new(&).parse(argv)
      raise OptionParser::ParseError, 'unexpected arguments' unless remaining.empty?
    end

    def self.read_line_file(path)
      raw = read_text_file(path)
      raw.valid_encoding? ? raw.sub(/\r?\n\z/, '') : raw
    end

    def self.read_text_file(path) = File.binread(path).force_encoding(Encoding::UTF_8)
  end
end
