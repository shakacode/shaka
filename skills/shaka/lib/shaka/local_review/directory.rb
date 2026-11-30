# frozen_string_literal: true

require 'fileutils'
require 'tmpdir'
require_relative '../error'
require_relative 'executable'

module Shaka
  # Locates the checkout without starting Git and supplies a separate launch directory.
  module LocalReviewDirectory
    def self.checkout(path)
      directory = File.realpath(path)
      until File.exist?(File.join(directory, '.git'))
        parent = File.dirname(directory)
        raise Error, '--root is not inside a Git checkout' if parent == directory

        directory = parent
      end
      directory
    end

    def self.tempdir!(root)
      directory = File.realpath(Dir.tmpdir)
      if LocalReviewExecutable.candidate_owned?(directory, root)
        raise Error, 'Temporary reviewer directory is inside the candidate checkout'
      end

      directory
    end

    def self.with_temporary(root)
      directory = Dir.mktmpdir('shaka-review-git-', tempdir!(root))
      yield directory
    ensure
      remove(directory) if directory
    end

    # A process that outlived Windows cleanup may still hold the directory open.
    def self.remove(directory)
      FileUtils.remove_entry(directory)
    rescue SystemCallError => e
      warn "shaka: Could not remove the temporary review Git directory (#{e.class})"
    end
    private_class_method :remove
  end
end
