# frozen_string_literal: true

require 'digest'
require 'find'

module Shaka
  # Reads one installed skill folder's files for InstalledSkill, within its time budget.
  module InstalledSkillFiles
    NOT_SKILL_FILES = %r{\A\.git(/|\z)|(\A|/)\.DS_Store\z}
    # A larger file is not read into memory, so its skill matches nothing.
    LARGEST = 10 * 1024 * 1024
    # On Windows NONBLOCK aliases WRONLY. On POSIX it keeps a replacement pipe from blocking open.
    READ_FLAGS = File::RDONLY | File::BINARY | (File::ALT_SEPARATOR ? 0 : File::NONBLOCK)

    private

    def paths
      files = []
      Find.find(@path, ignore_error: false) do |file|
        @remaining.call
        path = file.delete_prefix("#{@path}/")
        Find.prune if NOT_SKILL_FILES.match?(path)
        files << path unless File.lstat(file).directory?
        @remaining.call
      end
      files.sort
    end

    # Anything but a link or a regular file, such as a pipe that would never finish reading, matches nothing.
    def blob?(file, mode, id)
      @remaining.call
      return false if File.symlink?(file)

      @remaining.call
      File.open(file, READ_FLAGS) do |io|
        stat = io.stat
        next false unless comparable?(stat, mode)

        @remaining.call
        content = io.read(stat.size + 1).to_s
        content.bytesize == stat.size && hash?(content, id)
      end
    end

    def comparable?(stat, mode)
      stat.file? && stat.size <= LARGEST && (File::ALT_SEPARATOR || stat.mode.anybits?(0o100) == (mode == '100755'))
    end

    def hash?(content, id) = Digest::SHA1.hexdigest("blob #{content.bytesize}\0#{content}") == id

    def full(path) = File.join(@path, path)
  end
end
