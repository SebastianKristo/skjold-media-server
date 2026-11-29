import { useNavigate } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { Library } from '../api/types';
import { useAuth } from '../auth/AuthContext';
import { errorMessage } from '../utils/hooks';
import { ADMIN_LIBRARIES_HREF } from './adminLink';
import { Icon } from './Icon';
import { Menu } from './Menu';
import { useToast } from './Toast';

/** ⋮ next to the library name in page headers (admins): scan, refresh metadata, edit library. */
export function LibraryMenu({ library }: { library: Library | null | undefined }) {
  const { user } = useAuth();
  const notify = useToast();
  const navigate = useNavigate();
  if (!user?.isAdmin || !library) return null;
  const scan = async (full: boolean) => {
    try {
      await api.scanLibrary(library.id, full);
      notify(full ? `Oppdaterer metadata i ${library.name} …` : `Skanner ${library.name} …`, 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };
  return (
    <Menu
      label={`Valg for ${library.name}`}
      align="left"
      buttonClassName="phead__icon phead__more"
      trigger={<Icon name="moreVertical" size={20} />}
      items={[
        { label: 'Skann bibliotek', icon: 'refresh', onSelect: () => void scan(false) },
        { label: 'Oppdater metadata', icon: 'download', onSelect: () => void scan(true) },
        'separator',
        { label: 'Rediger bibliotek', icon: 'pencil', onSelect: () => navigate(ADMIN_LIBRARIES_HREF) },
      ]}
    />
  );
}
