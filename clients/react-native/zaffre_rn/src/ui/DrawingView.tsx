// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { ReactNode } from 'react';
import { StyleSheet, View } from 'react-native';
import Svg, { Circle, Line, Path, Rect, Text as SvgText } from 'react-native-svg';

import type { Drawing, Shape } from './drawing';

function element(shape: Shape, key: number) {
  switch (shape.kind) {
    case 'line':
      return <Line key={key} x1={shape.x1} y1={shape.y1} x2={shape.x2} y2={shape.y2} stroke={shape.stroke} strokeWidth={1} />;
    case 'path':
      return (
        <Path
          key={key}
          d={shape.d}
          fill={shape.fill ?? 'none'}
          stroke={shape.stroke}
          strokeWidth={shape.stroke === undefined ? undefined : (shape.strokeWidth ?? 1)}
          strokeOpacity={shape.strokeOpacity}
          strokeLinejoin="round"
          strokeLinecap="round"
        />
      );
    case 'rect':
      return (
        <Rect
          key={key}
          x={shape.x}
          y={shape.y}
          width={shape.width}
          height={shape.height}
          rx={shape.corner}
          fill={shape.fill}
          stroke={shape.stroke}
          strokeWidth={shape.stroke === undefined ? undefined : 1}
        />
      );
    case 'circle':
      return (
        <Circle
          key={key}
          cx={shape.cx}
          cy={shape.cy}
          r={shape.r}
          fill={shape.fill}
          stroke={shape.stroke}
          strokeWidth={shape.stroke === undefined ? undefined : (shape.strokeWidth ?? 1)}
        />
      );
    case 'text':
      return (
        <SvgText key={key} x={shape.x} y={shape.y} textAnchor={shape.anchor} fontSize={shape.size} fontWeight={shape.weight} fill={shape.fill}>
          {shape.text}
        </SvgText>
      );
  }
}

/**
 * Draws a `Drawing` as wide as its container, up to 520 points. On a tablet
 * a wider graph would draw its 11-unit labels at twice their size. The view
 * is one image to a screen reader, with `label` as its description.
 * `children` are laid over the graph, and the Soak test page puts its tap
 * area there.
 */
export function DrawingView({ drawing, label, testID, children }: { drawing: Drawing; label: string; testID?: string; children?: ReactNode }) {
  return (
    <View
      accessible
      accessibilityRole="image"
      accessibilityLabel={label}
      testID={testID}
      style={[styles.frame, { aspectRatio: drawing.width / drawing.height }]}
    >
      <Svg width="100%" height="100%" viewBox={`0 0 ${drawing.width} ${drawing.height}`}>
        {drawing.shapes.map(element)}
      </Svg>
      {children}
    </View>
  );
}

const styles = StyleSheet.create({
  frame: { width: '100%', maxWidth: 520 },
});
