# frozen_string_literal: true

module Eikogram
  module Cgm
    module Svg
      # Process attributes at their position in the stream. Only delimiters
      # and encoding settings already consumed by the parser need no output.
      class Converter
        STRUCTURE = [
          "NO-OP", "BEGIN METAFILE", "END METAFILE", "METAFILE VERSION",
          "BEGIN PICTURE", "BEGIN PICTURE BODY", "END PICTURE",
          "VDC TYPE", "INTEGER PRECISION", "REAL PRECISION", "INDEX PRECISION",
          "COLOUR INDEX PRECISION", "VDC INTEGER PRECISION",
          "VDC REAL PRECISION",
          "COLOUR SELECTION MODE", "LINE WIDTH SPECIFICATION MODE",
          "EDGE WIDTH SPECIFICATION MODE"
        ].freeze

        def initialize(document, picture)
          @document = document
          @picture = picture
          @picture_count = 0
          @viewport = Viewport.new(document.vdc_type)
          @style = Style.new(@viewport)
          @geometry = Geometry.new(@viewport, @style)
          @body = +""
          @losses = []
        end

        def convert
          @document.each { |element| visit(element) }
          # A stream without picture delimiters uses the default viewport.
          count = [@picture_count, 1].max
          unless @picture.is_a?(Integer) && @picture.between?(0, count - 1)
            raise IndexError, "no picture #{@picture}"
          end

          Result.new(svg: @viewport.wrap(@body), losses: @losses.freeze)
        end

        private

        def visit(element)
          if element.name == "BEGIN PICTURE"
            @current = @picture_count
            @picture_count += 1
          end
          convert_element(element)
          @current = nil if element.name == "END PICTURE"
        end

        def convert_element(element)
          if element.decode_error
            record_loss(element, element.decode_error.message)
          elsif @current && @current != @picture
            record_loss(element, "belongs to picture #{@current}")
          elsif !STRUCTURE.include?(element.name)
            render(element)
          end
        rescue Unsupported => e
          record_loss(element, e.message)
        end

        def record_loss(element, reason)
          @losses << Loss.new(element.element_class, element.identifier,
                              element.name, element.offset, reason)
        end

        def render(element)
          parameters = element.parameters
          case element.name
          when "VDC EXTENT" then @viewport.extent = parameters
          when "SCALING MODE" then @viewport.scaling = parameters
          when "COLOUR PRECISION" then @style.colour_bits = parameters.bits
          else
            render_drawing(element)
          end
        end

        def render_drawing(element)
          case element.element_class
          when 4 then @body << @geometry.draw(element)
          when 5 then @style.apply(element)
          else raise Unsupported, "unsupported element"
          end
        end
      end
    end
  end
end
