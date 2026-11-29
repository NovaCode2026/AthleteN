import { Platform } from 'react-native';
import * as Device from 'expo-device';
import * as Notifications from 'expo-notifications';
import Constants from 'expo-constants';
import { router } from 'expo-router';
import { supabase } from '@/lib/supabase';

export const ATHLETEN_NOTIFICATION_CHANNEL_ID = 'athleten-default-v2';

let registeredPushToken: string | null = null;
let registeredPushUserId: string | null = null;
let pushRegistrationGeneration = 0;
let pushTokenWriteQueue: Promise<void> = Promise.resolve();

function serializePushTokenWrite<T>(operation: () => Promise<T>): Promise<T> {
  const result = pushTokenWriteQueue.then(operation);
  pushTokenWriteQueue = result.then(() => undefined, () => undefined);
  return result;
}

function isFirebaseConfigurationError(error: unknown) {
  const message = error instanceof Error ? error.message : String(error ?? '');
  return /FirebaseApp is not initialized|Unable to get Firebase Messaging instance|googleServicesFile|Default FirebaseApp/i.test(message);
}

function getExpoProjectId() {
  return Constants.expoConfig?.extra?.eas?.projectId ??
    Constants.easConfig?.projectId ??
    process.env.EXPO_PUBLIC_EAS_PROJECT_ID;
}

Notifications.setNotificationHandler({
  handleNotification: async () => ({
    shouldPlaySound: true,
    shouldSetBadge: true,
    shouldShowBanner: true,
    shouldShowList: true,
  }),
});

export async function registerForPushNotifications(
  userId: string,
  options: { requestPermission?: boolean } = {}
) {
  const generation = ++pushRegistrationGeneration;
  if (!Device.isDevice) return { token: null, reason: 'physical-device-required' as const };

  if (Platform.OS === 'android') {
    await Notifications.setNotificationChannelAsync(ATHLETEN_NOTIFICATION_CHANNEL_ID, {
      name: 'AthleteN',
      importance: Notifications.AndroidImportance.MAX,
      vibrationPattern: [0, 250, 250, 250],
      sound: 'default',
    });
  }

  const current = await Notifications.getPermissionsAsync();
  let status = current.status;
  if (status !== 'granted') {
    // On foreground resume, check the system setting without repeatedly
    // prompting. This lets users enable notifications in Android Settings
    // and have AthleteN register the token when they return to the app.
    if (options.requestPermission === false) {
      return { token: null, reason: 'permission-denied' as const };
    }
    const requested = await Notifications.requestPermissionsAsync();
    status = requested.status;
  }
  if (status !== 'granted') return { token: null, reason: 'permission-denied' as const };

  const projectId = getExpoProjectId();
  if (!projectId) return { token: null, reason: 'expo-project-id-missing' as const };

  let token: string;
  try {
    token = (await Notifications.getExpoPushTokenAsync({ projectId })).data;
  } catch (error) {
    if (Platform.OS === 'android' && isFirebaseConfigurationError(error)) {
      return { token: null, reason: 'firebase-config-missing' as const };
    }
    throw error;
  }
  if (generation !== pushRegistrationGeneration) {
    return { token: null, reason: 'registration-cancelled' as const };
  }

  // Serialize token writes and stale-write cleanup. Otherwise an older
  // upsert can finish after a newer registration and delete the newer row
  // (especially when Android returns the same token for both requests).
  const persisted = await serializePushTokenWrite(async () => {
    if (generation !== pushRegistrationGeneration) return false;

    const { error } = await supabase.from('device_push_tokens').upsert(
      {
        user_id: userId,
        token,
        platform: Platform.OS,
        app_version: Constants.expoConfig?.version ?? null,
        last_seen_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      },
      { onConflict: 'token' }
    );
    if (error) throw error;

    // If account switching/sign-out happened during the database write, remove
    // only this stale owner row before allowing a newer queued registration.
    if (generation !== pushRegistrationGeneration) {
      const cleanup = await supabase
        .from('device_push_tokens')
        .delete()
        .eq('user_id', userId)
        .eq('token', token);
      if (cleanup.error) throw cleanup.error;
      return false;
    }
    return true;
  });

  if (!persisted || generation !== pushRegistrationGeneration) {
    return { token: null, reason: 'registration-cancelled' as const };
  }

  registeredPushToken = token;
  registeredPushUserId = userId;
  return { token, reason: 'registered' as const };
}

export async function unregisterPushNotifications(userId: string) {
  if (!userId) return;

  // Invalidate any registration request that has not completed yet. A later
  // sign-in/registration supersedes this cleanup if it starts while token
  // discovery is still in flight.
  pushRegistrationGeneration += 1;
  const generation = pushRegistrationGeneration;

  let token = registeredPushUserId === userId ? registeredPushToken : null;
  if (!token && Device.isDevice) {
    const permission = await Notifications.getPermissionsAsync();
    const projectId = getExpoProjectId();
    if (permission.status === 'granted' && projectId) {
      try {
        token = (await Notifications.getExpoPushTokenAsync({ projectId })).data;
      } catch {
        // If native FCM isn't configured, sign-out must still complete.
        token = null;
      }
    }
  }

  if (token) {
    await serializePushTokenWrite(async () => {
      if (generation !== pushRegistrationGeneration) return;
      const { error } = await supabase
        .from('device_push_tokens')
        .delete()
        .eq('user_id', userId)
        .eq('token', token);
      if (error) throw error;
    });
  }

  if (generation === pushRegistrationGeneration && registeredPushUserId === userId) {
    registeredPushToken = null;
    registeredPushUserId = null;
  }
}

async function acknowledgeMessageDelivery(data: Record<string, unknown> | undefined) {
  const messageId = data?.messageId;
  if (typeof messageId !== 'string' || !messageId) return;
  const { error } = await supabase.rpc('mark_messages_delivered', { p_message_ids: [messageId] });
  if (error) {
    // The in-app message screen will retry the acknowledgement when it loads.
    console.warn('AthleteN could not acknowledge a push-delivered message yet.');
  }
}

async function markNotificationRead(data: Record<string, unknown> | undefined) {
  const notificationId = data?.notificationId;
  if (typeof notificationId !== 'string' || !notificationId) return;
  const { error } = await supabase
    .from('notifications')
    .update({ read_at: new Date().toISOString() })
    .eq('id', notificationId)
    .is('read_at', null);
  if (error) {
    // RLS or a removed notification must not block safe deep-link navigation.
    console.warn('AthleteN could not mark the push notification as read.');
  }
}

async function handleNotificationResponse(data: Record<string, unknown> | undefined) {
  await markNotificationRead(data);
  void acknowledgeMessageDelivery(data);

  // Message pushes carry the message ID, not a conversation ID. Resolve the
  // conversation under the signed-in user's RLS context before deep-linking.
  if (
    data?.notificationType === 'message' &&
    typeof data.messageId === 'string' &&
    data.messageId
  ) {
    const { data: message, error } = await supabase
      .from('messages')
      .select('conversation_id')
      .eq('id', data.messageId)
      .maybeSingle();

    if (!error && message?.conversation_id) {
      router.push({
        pathname: '/messages',
        params: { conversationId: String(message.conversation_id) },
      } as never);
      return;
    }

    router.push('/notifications' as never);
    return;
  }

  if (typeof data?.attendanceRecordId === 'string' && data.attendanceRecordId) {
    router.push({
      pathname: '/notifications',
      params: { attendanceRecordId: data.attendanceRecordId },
    } as never);
    return;
  }

  if (typeof data?.announcementId === 'string' && data.announcementId) {
    router.push({
      pathname: '/notifications',
      params: { announcementId: data.announcementId },
    } as never);
    return;
  }

  if (typeof data?.trainingGroupSessionId === 'string' && data.trainingGroupSessionId) {
    router.push({
      pathname: '/notifications',
      params: { trainingGroupSessionId: data.trainingGroupSessionId },
    } as never);
    return;
  }

  const route = data?.route;
  if (typeof route === 'string' && route.startsWith('/') && !route.startsWith('//')) {
    router.push(route as never);
  } else {
    router.push('/notifications' as never);
  }
}

export function attachNotificationListeners() {
  const handledResponses = new Set<string>();
  const handleResponse = (event: Notifications.NotificationResponse) => {
    const identifier = event.notification.request.identifier;
    if (identifier && handledResponses.has(identifier)) return;
    if (identifier) handledResponses.add(identifier);
    void handleNotificationResponse(event.notification.request.content.data);
  };

  const received = Notifications.addNotificationReceivedListener((notification) => {
    void acknowledgeMessageDelivery(notification.request.content.data);
  });
  const response = Notifications.addNotificationResponseReceivedListener(handleResponse);

  // A tap that launches a terminated app is not guaranteed to arrive through
  // the live listener. Recover the last response once the authenticated app
  // installs its notification listeners.
  void Notifications.getLastNotificationResponseAsync()
    .then(async (lastResponse) => {
      if (!lastResponse) return;
      handleResponse(lastResponse);
      if (Notifications.clearLastNotificationResponseAsync) {
        await Notifications.clearLastNotificationResponseAsync();
      }
    })
    .catch(() => {
      // Live listeners remain active if the last-response lookup is unavailable.
    });

  return () => {
    received.remove();
    response.remove();
  };
}
