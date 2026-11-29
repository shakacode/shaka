# frozen_string_literal: true

require 'json'
require 'optparse'
require_relative 'opening_parse'

module Shaka
  # Applies the opening rules to a parse returned by the host model.
  module OpeningVerdictCommand
    def self.run(arguments)
      options = { with_prose: false }
      parser = option_parser(options)
      parser.parse!(arguments)
      return 0.tap { puts parser } if options.delete(:help)

      raise OptionParser::InvalidArgument, parser.banner unless arguments.size == 1

      puts JSON.generate(OpeningParse.new(**options).call(arguments.first))
      0
    rescue OptionParser::ParseError => e
      warn "shaka: #{e.message}"
      1
    end

    def self.option_parser(options)
      OptionParser.new do |flags|
        flags.banner = 'Usage: shaka opening-verdict PARSE.json [--with-prose]'
        flags.on('--with-prose', 'Check the unclear terms from a description parse') { options[:with_prose] = true }
        flags.on('-h', '--help', 'Show usage') { options[:help] = true }
      end
    end
    private_class_method :option_parser
  end
end
