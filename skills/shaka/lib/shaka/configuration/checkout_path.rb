# frozen_string_literal: true

require 'pathname'
require_relative '../error'

module Shaka
  module Configuration
    # Refuses a per-machine file a branch could supply. Below the home directory every step must be
    # a real directory or file, not a link, so the lookup cannot be routed; the home directory, as
    # written and resolved, and the file itself must lie outside the checkout under review.
    module CheckoutPath
      module_function

      def refuse_inside!(path, home, root)
        linked = below(path, home).find { File.symlink?(it) }
        raise Error, "#{linked} is a link; Shaka reads #{path} only through real directories" if linked

        places = [File.expand_path(home), File.realpath(home), File.realpath(path)]
        return unless places.any? { |place| inside?(place, root) }

        raise Error, "#{path} resolves inside the checkout under review; move it out of the repository"
      end

      # The file and each directory between it and the home directory.
      def below(path, home)
        top = File.expand_path(home)
        Pathname(File.expand_path(path)).ascend.map(&:to_s).take_while { it != top && it.start_with?("#{top}/") }
      end

      def inside?(place, root)
        [File.expand_path(root), File.realpath(root)].uniq.any? { |checkout| place.start_with?("#{checkout}/") }
      end
    end
  end
end
