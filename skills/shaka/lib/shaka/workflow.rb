# frozen_string_literal: true

require 'optparse'
require_relative 'call_log'
require_relative 'error'
require_relative 'workflow_config'

module Shaka
  # Renders the validated workflow for an agent host.
  class Workflow
    PACKAGE_ROOT = File.expand_path('../../..', File.dirname(WorkflowConfig::PATH))
    TOKENS = {
      'package_root' => PACKAGE_ROOT
    }.freeze
    # What `--phase` accepts: each phase, then the standing rules that apply in all of them.
    PARTS = [*WorkflowConfig::PHASE_IDS, 'always'].freeze

    def self.run(arguments)
      new(arguments).run
    rescue OptionParser::ParseError, Shaka::Error => e
      warn "shaka: #{e.message}"
      1
    end

    def initialize(arguments)
      @arguments = arguments.dup
      @parts = []
    end

    def run
      parser = option_parser
      parser.parse!(@arguments)
      return help(parser) if @help

      raise OptionParser::InvalidArgument, parser.to_s unless @arguments.empty?

      puts render(WorkflowConfig.load, parts: @parts)
      $stdout.flush # A reader that closed early fails here, before the log says the phases printed.
      CallLog.tag(workflow_phases: @parts.uniq.join(',')) if @parts.any?
      0
    end

    # Development reports use the same renderer as the agent's workflow command. Naming parts prints only
    # those, but every part is still expanded, so a broken template fails whichever part is loaded.
    def render(config, parts: [])
      header = ["# #{config.fetch('title')}", expand(config.fetch('purpose')),
                "Workflow source: `#{WorkflowConfig::PATH}`"]
      sections = sections(config)
      (parts.empty? ? [*header, *sections.values] : sections.slice(*(PARTS & parts)).values).join("\n\n")
    end

    private

    def sections(config)
      phases = config.fetch('phases').each_with_index.to_h do |phase, index|
        [phase.fetch('id'), render_phase(phase, index + 1)]
      end
      phases.merge('always' => "## Always\n\n#{expand(config.fetch('always')).strip}\n\n" \
                               "## Code quality\n\n#{expand(config.fetch('code_quality')).strip}")
    end

    def option_parser
      OptionParser.new do |flags|
        flags.banner = 'Usage: shaka workflow [--phase ID]...'
        flags.on('--phase ID', 'Print only this phase; repeat for several', "(#{PARTS.join(', ')})") { add_part(it) }
        flags.on('-h', '--help', 'Show usage') { @help = true }
      end
    end

    def add_part(id)
      raise OptionParser::InvalidArgument, "#{id}; use #{PARTS.join(', ')}" unless PARTS.include?(id)

      @parts << id
    end

    def help(parser)
      puts parser
      0
    end

    def render_phase(phase, number)
      "## #{number}. #{phase.fetch('title')}\n\n#{expand(phase.fetch('body')).strip}\n\n" \
        "**Done when:** #{expand(phase.fetch('done_when')).strip}"
    end

    def expand(text)
      expanded = text.gsub(/\{\{([^{}]+)\}\}/) do
        TOKENS.fetch(Regexp.last_match(1)) { raise Error, 'workflow.yml contains an unknown template token' }
      end
      raise Error, 'workflow.yml contains an unknown template token' if expanded.include?('{{')

      expanded
    end
  end
end
