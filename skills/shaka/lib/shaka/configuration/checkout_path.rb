# frozen_string_literal: true

require 'pathname'
require_relative '../error'

module Shaka
  module Configuration
    # Refuses a per-machine file whose lookup passes through the checkout under review, so a branch
    # cannot supply it. Every step of the lookup is checked as written, along with every link hop it
    # passes through, bounded so a link cycle ends.
    module CheckoutPath
      module_function

      def refuse_inside!(path, root)
        checkouts = [File.expand_path(root), File.realpath(root)].uniq
        return unless lookup_steps(path).any? { |step| checkouts.any? { |checkout| step.start_with?("#{checkout}/") } }

        raise Error, "#{path} resolves inside the checkout under review; move it out of the repository"
      end

      # Each step as written and as resolved, and each link target, read against the real directory
      # the link sits in, as the operating system reads it.
      def lookup_steps(path)
        pending = [File.expand_path(path)]
        steps = []
        until pending.empty? || steps.size > 200
          Pathname(pending.shift).ascend.map(&:to_s).each do |step|
            next if steps.include?(step)

            steps.push(step, *resolved(step))
            pending << link_target(step) if File.symlink?(step)
          end
        end
        steps
      end

      def resolved(step) = File.exist?(step) ? [File.realpath(step)] : []

      def link_target(step)
        directory = File.dirname(step)
        File.expand_path(File.readlink(step), File.exist?(directory) ? File.realpath(directory) : directory)
      end
    end
  end
end
