# frozen_string_literal: true

module Eikogram
  module Cgm
    module Svg
      # All output values are generated from decoded numbers and style
      # constants. No source strings are interpolated into XML.
      class Geometry
        def initialize(viewport, style)
          @viewport = viewport
          @style = style
        end

        def draw(element)
          parameters = element.parameters
          case element.name
          when "POLYLINE" then polyline(parameters.points)
          when "DISJOINT POLYLINE" then disjoint(parameters.points)
          when "POLYGON" then polygon(parameters.points)
          when "POLYGON SET" then polygon_set(parameters.vertices)
          else raise Unsupported, "unsupported primitive"
          end
        end

        private

        def coordinates(points)
          points.map { |point| @viewport.point(point) }.join(" ")
        end

        def polyline(points)
          raise Unsupported, "incomplete polyline" if points.size < 2

          data = coordinates(points)
          %(<polyline points="#{data}" fill="none" #{@style.line}/>\n)
        end

        def disjoint(points)
          if points.empty? || points.size.odd?
            raise Unsupported, "expected pairs of points"
          end

          data = points.each_slice(2).map { |pair| "M#{coordinates(pair)}" }
          path(data.join(" "), %(fill="none" #{@style.line}))
        end

        def polygon(points)
          raise Unsupported, "incomplete polygon" if points.size < 3

          shape = %(<polygon points="#{coordinates(points)}")
          stroke = @style.edge_visible ? @style.edge : 'stroke="none"'
          result = +""
          if @style.hollow?
            result << %(#{shape} fill="none" #{@style.boundary}/>\n)
            return result unless @style.edge_visible
          end
          result << %(#{shape} #{@style.area} #{stroke}/>\n)
        end

        # A single even-odd fill preserves holes and overlapping contours.
        # The edge flags affect only the edge stroke, never the fill boundary.
        def polygon_set(vertices)
          rings = contours(vertices)
          data = rings.map { |ring| closed_path(ring) }.join(" ")
          stroke = @style.hollow? ? @style.boundary : 'stroke="none"'
          result = path(data, "#{@style.area} #{stroke}")
          result << edges(rings) if @style.edge_visible
          result
        end

        def contours(vertices)
          rings = vertices.slice_after(&:close).to_a
          if rings.empty? || rings.any? { |ring| ring.size < 3 }
            raise Unsupported, "incomplete polygon set"
          end

          rings
        end

        def path(data, attributes)
          %(<path d="#{data}" #{attributes}/>\n)
        end

        def closed_path(ring)
          "M#{coordinates(ring.map(&:point))} Z"
        end

        def edges(rings)
          data = rings.filter_map { |ring| visible_edges(ring) }
          return "" if data.empty?

          path(data.join(" "), %(fill="none" #{@style.edge}))
        end

        def visible_edges(ring)
          return unless ring.any?(&:visible)

          gap = ring.index { |vertex| !vertex.visible }
          return closed_path(ring) unless gap

          # Start after a gap so a run crossing the closure keeps its join.
          edge_runs(ring.rotate(gap + 1))
        end

        def edge_runs(ordered)
          ordered.slice_after { |vertex| !vertex.visible }.filter_map do |run|
            "M#{coordinates(run.map(&:point))}" if run.size > 1
          end.join(" ")
        end
      end
    end
  end
end
