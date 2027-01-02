# frozen_string_literal: true

module Shaka
  # The words WIP Details shows for a missing Owner or Chat link value, and how its readers turn them back into the
  # UNKNOWN that every check compares. It stays outside publication/ so a rendering preview uses the same copy as
  # the installed readers: without it, the renderer keeps UNKNOWN.
  module WipWords
    SHOWN = { 'withheld' => 'Withheld', 'unavailable' => 'Not available', 'invalid' => 'Not available' }.freeze

    module_function

    def shown(value, disposition) = value == 'UNKNOWN' ? SHOWN.fetch(disposition, value) : value

    def supplied(cell)
      parts = cell.split('·', -1).map(&:strip)
      return cell unless parts.any? { |part| SHOWN.value?(part) }

      parts.map { |part| SHOWN.value?(part) ? 'UNKNOWN' : part }.join(' · ')
    end

    # An agent may copy shown cells back into the wip object.
    def read_back(wip)
      return wip unless wip.is_a?(Hash)

      wip.merge(wip.slice('owner', 'thread').transform_values { |text| text.is_a?(String) ? supplied(text) : text })
    end
  end
end
