# frozen_string_literal: true

module Trifle
  module Stats
    module Path
      # All updated drivers use this codec; historical fields are not migrated.
      module Codec
        VERSION = 1
        ENCODINGS = {
          "\0" => '%00', '"' => '%22', '%' => '%25', '.' => '%2E',
          '*' => '%2A', '$' => '%24', '\\' => '%5C'
        }.freeze
        DECODINGS = ENCODINGS.invert.freeze

        module_function

        def encode(segment)
          segment.gsub(/[\x00"%.*$\\]/) { |char| ENCODINGS.fetch(char) }
        end

        def decode(segment)
          segment.gsub(/%[0-9A-F]{2}/) { |encoded| DECODINGS.fetch(encoded, encoded) }
        end
      end
    end
  end
end
