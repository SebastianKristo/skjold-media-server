// Round avatar: the user's profile picture (from Skjold Cloud / login, or uploaded) or the first letter.
import { useState } from 'react';
import { mediaUrl } from '../api/client';
import type { User } from '../api/types';

export function UserAvatar({ user, small }: { user: Pick<User, 'username' | 'displayName' | 'avatarUrl'> | null | undefined; small?: boolean }) {
  const [broken, setBroken] = useState<string | null>(null);
  const src = mediaUrl(user?.avatarUrl);
  const cls = `avatar-circle ${small ? 'avatar-circle--sm' : ''}`;
  if (src && broken !== src) return <img className={`${cls} avatar-circle--img`} src={src} alt="" onError={() => setBroken(src)} />;
  return <span className={cls}>{(user?.displayName || user?.username || '?').slice(0, 1).toUpperCase()}</span>;
}
