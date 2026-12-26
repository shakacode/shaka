# frozen_string_literal: true

require_relative 'attention'
require_relative 'error'
require_relative 'publication/managed_region'
require_relative 'publication_sections'

module Shaka
  # Keeps awaiting-answer aligned with the description's decisions list.
  class DecisionLabels
    # A closed fence hides the marker. An unclosed opener does not, so a broken
    # fence in an earlier section cannot drop a published question.
    # The opener is atomic, so it cannot shrink to let a later shorter fence close it.
    # As in CommonMark, a backtick opener's info string has no backticks; such a line is inline code.
    # At the top level, four leading spaces indicate indented code.
    OPENER = /(?<fence>(?>(?<mark>[`~])\k<mark>{2,}))(?:(?<=~)[^\n]*|[^`\n]*)/
    FENCE = /
      ^[ ]{0,3}#{OPENER}\n
      .*?^[ ]{0,3}\k<fence>\k<mark>*[ \t]*$
    /mx

    # Accept the direct numbered example without guessing whether other
    # indentation belongs to a list. The required blank line after the title
    # ends ordinary HTML blocks before the example starts.
    NUMBERED_EXAMPLE = /
      ^1\.[ ][[:alnum:]][^\n]*\n(?:[ \t]*\n)+
      [ ]{4}#{OPENER}\n
      [ ]{4}#{Regexp.escape(PublicationSections::MARKER)}[ \t]*\n
      [ ]{4}\k<fence>\k<mark>*[ \t]*$
    /x
    # Shaka publishes the chat name on one line. Do not infer whether
    # arbitrary surrounding fences belong to HTML, a list or the page.
    CHAT_NAME = /(?:\A|^[ \t]*\n)(?<chat>```|~~~)text\n(?![ \t]*\k<chat>)[^\n]+\n\k<chat>$/
    TOP_LEVEL_OPENER = /^ {0,3}#{OPENER}$/
    RAW_HTML = /^ {0,3}<(?:[?]|!(?!--[^\n]*-->)|(?:pre|script|style|textarea)(?=[\s>]|$))/i

    def self.guard(github, content, existing_body = nil)
      decisions = list(content)
      if decisions.nil? && asks_for_decisions?(existing_body)
        raise Error, 'Pass decisions or an empty list; the pull request already asks for decisions.'
      end
      return if decisions.nil? || decisions.empty?
      raise Error, 'Pull request is not open.' unless github.state_snapshot['state'] == 'OPEN'

      Attention.new(github).refuse_merge_wait
    end

    def self.sync(github, content, manage_qa: false)
      decisions = list(content)
      return if decisions.nil?

      attention = Attention.new(github, manage_qa:)
      decisions.empty? ? attention.release_answer : attention.call(state: 'answer', refuse_merge: true)
    end

    # Only count markers in the requested region, but keep the surrounding
    # HTML and fence context when deciding whether a list example qualifies.
    def self.asks_for_decisions?(body, managed_only: false)
      text = body.to_s.gsub("\r\n", "\n")
      if numbered_examples?(text)
        text.gsub!(NUMBERED_EXAMPLE) { |example| example.sub("\n    #{PublicationSections::MARKER}", "\n    [code]") }
      end
      scope = managed_only ? Publishing.managed_region(text).to_s : text
      scope.gsub(FENCE, '').each_line.any? { |line| line.strip == PublicationSections::MARKER }
    end

    def self.numbered_examples?(text)
      context = text.gsub(CHAT_NAME, '[code]')
      !RAW_HTML.match?(context) && !TOP_LEVEL_OPENER.match?(context)
    end

    def self.list(content)
      return unless content.key?('decisions')

      decisions = content['decisions']
      raise Error, 'Publication decisions must be a list.' unless decisions.is_a?(Array)

      decisions
    end

    private_class_method :list, :numbered_examples?
  end
end
