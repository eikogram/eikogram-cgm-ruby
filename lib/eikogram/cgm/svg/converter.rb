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
          # Only streams without explicit pictures have an implicit picture.
          @current = 0 unless document.any? { |e| e.name == "BEGIN PICTURE" }
          @viewport = Viewport.new(document.vdc_type)
          @style = Style.new(@viewport)
          @geometry = Geometry.new(@viewport, @style)
          @body = +""
          @losses = []
        end

        def convert
          @document.each { |element| visit(element) }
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
          reason = exclusion_reason(element)
          return record_loss(element, reason) if reason

          render(element) unless STRUCTURE.include?(element.name)
        rescue Unsupported => e
          record_loss(element, e.message)
        end

        def exclusion_reason(element)
          return element.decode_error.message if element.decode_error
          return if @current == @picture
          return "belongs to picture #{@current}" if @current

          # Picture descriptors, controls, primitives and attributes.
          if (2..5).cover?(element.element_class)
            "outside any picture"
          end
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
          when "COLOUR PRECISION"
            @style.colour_maximum = parameters.unsigned_maximum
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
