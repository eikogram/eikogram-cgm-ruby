# frozen_string_literal: true

module Eikogram
  module Cgm
    # The binary encoding of CGM, specified by ISO/IEC 8632-3.
    module Binary
      autoload :Cursor, "eikogram/cgm/binary/cursor"
      autoload :Decoder, "eikogram/cgm/binary/decoder"
      autoload :Framer, "eikogram/cgm/binary/framer"
      autoload :Parser, "eikogram/cgm/binary/parser"

      # Both parsers store parameter octets at the precision in force for
      # each element. Reframe those bytes directly to keep numeric values
      # exact and preserve the payloads of untyped elements.
      def self.serialize(document)
        document.each_with_object("".b) do |element, output|
          output << Framer.encode(element.element_class, element.identifier,
                                  element.octets)
        end
      end
    end
  end
end
