import { useEffect, useRef, useState, type ReactNode } from 'react';
import { Icon, type IconName } from './Icon';

export interface MenuItem {
  label: string;
  icon?: IconName;
  onSelect: () => void;
  danger?: boolean;
  checked?: boolean;
  hidden?: boolean;
}

interface Props {
  label: string;
  /** Button content; defaults to "…" icon. */
  trigger?: ReactNode;
  items: (MenuItem | 'separator')[];
  align?: 'left' | 'right';
  buttonClassName?: string;
}

/** Popover menu button. Arrow keys move between items (spatial nav scope), Escape closes. */
export function Menu({ label, trigger, items, align = 'right', buttonClassName = 'icon-btn icon-btn--glass' }: Props) {
  const [open, setOpen] = useState(false);
  const wrap = useRef<HTMLDivElement>(null);
  const btn = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    if (!open) return;
    const onDown = (e: MouseEvent) => {
      if (wrap.current && !wrap.current.contains(e.target as Node)) setOpen(false);
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        setOpen(false);
        btn.current?.focus();
      }
    };
    document.addEventListener('mousedown', onDown);
    window.addEventListener('keydown', onKey, true);
    wrap.current?.querySelector<HTMLElement>('.menu__item')?.focus();
    return () => {
      document.removeEventListener('mousedown', onDown);
      window.removeEventListener('keydown', onKey, true);
    };
  }, [open]);

  const visible = items.filter((i) => i === 'separator' || !i.hidden);

  return (
    <div className="menu" ref={wrap}>
      <button
        ref={btn}
        className={buttonClassName}
        aria-haspopup="menu"
        aria-expanded={open}
        aria-label={label}
        title={label}
        onClick={() => setOpen((o) => !o)}
        data-nav
      >
        {trigger ?? <Icon name="more" size={22} strokeWidth={3} />}
      </button>
      {open && (
        <div className={`menu__popover glass menu__popover--${align}`} role="menu" data-nav-scope>
          {visible.map((item, i) =>
            item === 'separator' ? (
              <div key={`sep-${i}`} className="menu__sep" role="separator" />
            ) : (
              <button
                key={item.label}
                role="menuitem"
                className={`menu__item ${item.danger ? 'menu__item--danger' : ''}`}
                onClick={() => {
                  setOpen(false);
                  item.onSelect();
                }}
                data-nav
              >
                {item.icon && <Icon name={item.icon} size={18} />}
                <span>{item.label}</span>
                {item.checked && <Icon name="check" size={16} className="menu__check" />}
              </button>
            ),
          )}
        </div>
      )}
    </div>
  );
}
