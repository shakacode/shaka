# frozen_string_literal: true

require_relative '../error'

module Shaka
  class RepositoryConfig
    # Literal paths from the repository root, spelled as Git prints them. A review run also calls this,
    # because it reads the review section without the schema.
    module ExcludedPaths
      KEY = 'local_excluded_paths'
      LABEL = "review.#{KEY}".freeze

      def self.from(review)
        return [] unless review.key?(KEY)

        paths = review[KEY]
        raise Error, "#{LABEL} must be a list of paths" unless paths.is_a?(Array)

        invalid = paths.find { |path| !literal?(path) }
        return paths if invalid.nil? && !paths.include?(nil)

        raise Error, "#{LABEL} entries must be file or directory paths from the repository root, without " \
                     "wildcards, '..', or a leading or trailing slash: #{invalid.inspect}"
      end

      def self.validated(review) = review.tap { from(it) }
      def self.named_in?(file) = File.file?(file) && File.read(file).match?(/^[^#]*#{KEY}/o)

      def self.literal?(path)
        path.is_a?(String) && !path.empty? && !path.match?(/[\\*?\x00-\x1f]/) &&
          !path.split('/', -1).intersect?(['', '.', '..'])
      end
      private_class_method :literal?
    end
  end
end
