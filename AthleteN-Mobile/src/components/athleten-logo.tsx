import React from 'react';
import { Image } from 'expo-image';
import { Text, View } from 'react-native';

// App branding: the symbol is paired with the full ATHLETEN wordmark.
// Launcher/adaptive icons intentionally remain symbol-only.
const OFFICIAL_SYMBOL = require('@/assets/logo.png');

export default function AthleteNLogo({ width = 180, height = 58, style }: { width?: number; height?: number; style?: any }) {
  const symbolSize = Math.min(height, 56);
  return (
    <View
      style={[{ width, height, flexDirection: 'row', alignItems: 'center', gap: 9 }, style]}
      accessibilityLabel="AthleteN"
      accessible
    >
      <Image source={OFFICIAL_SYMBOL} style={{ width: symbolSize, height: symbolSize }} contentFit="contain" accessibilityLabel="AthleteN symbol" />
      <View style={{ flex: 1, justifyContent: 'center' }}>
        <Text style={{ color: '#F4F7FF', fontSize: Math.max(14, Math.min(23, height * 0.38)), fontWeight: '900', letterSpacing: 2.2 }} numberOfLines={1}>ATHLETEN</Text>
        <Text style={{ color: '#8FA8D5', fontSize: Math.max(6, Math.min(9, height * 0.14)), fontWeight: '800', letterSpacing: 1.15 }} numberOfLines={1}>THE ATHLETE OPERATING SYSTEM</Text>
      </View>
    </View>
  );
}
