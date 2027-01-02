# frozen_string_literal: true

module Eikogram
  module Cgm
    # One SVG per picture, with a stream-ordered ledger of omissions.
    module Svg
      autoload :Converter, "eikogram/cgm/svg/converter"
      autoload :Geometry, "eikogram/cgm/svg/geometry"
      autoload :Style, "eikogram/cgm/svg/style"
      autoload :Viewport, "eikogram/cgm/svg/viewport"

      Result = Data.define(:svg, :losses)
      Loss = Data.define(:element_class, :identifier, :name, :offset, :reason)

      # An element-local failure. Only this exception becomes a loss.
      class Unsupported < StandardError; end

      def self.convert(document, picture: 0)
        Converter.new(document, picture).convert
      end

      # The decoder returns exact rationals, which SVG cannot read as n/d.
      def self.number(value)
        return value.to_i.to_s if value.denominator == 1

        value.to_f.to_s
      end
    end
  end
end
