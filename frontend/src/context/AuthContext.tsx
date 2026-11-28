import React, { createContext, useContext, useEffect, useState, useMemo } from 'react';
import { UserProfile } from '../types';
import { keycloak, initKeycloak, getUserProfile, login, logout } from '../services/keycloak';

interface AuthContextType {
  user: UserProfile | null;
  isAuthenticated: boolean;
  isLoading: boolean;
  login: () => Promise<void>;
  logout: () => Promise<void>;
}

const AuthContext = createContext<AuthContextType>({
  user: null,
  isAuthenticated: false,
  isLoading: true,
  login: async () => {},
  logout: async () => {},
});

export const AuthProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [user, setUser] = useState<UserProfile | null>(null);
  const [isLoading, setIsLoading] = useState(true);

  useEffect(() => {
    let isActive = true;
    const syncUser = () => {
      if (isActive) setUser(getUserProfile());
    };
    const clearUser = () => {
      if (isActive) setUser(null);
    };

    keycloak.onAuthSuccess = syncUser;
    keycloak.onAuthRefreshSuccess = syncUser;
    keycloak.onAuthLogout = clearUser;

    initKeycloak()
      .then(syncUser)
      .catch((err) => {
        console.error('Keycloak initialization failed:', err);
      })
      .finally(() => {
        if (isActive) setIsLoading(false);
      });

    return () => {
      isActive = false;
      if (keycloak.onAuthSuccess === syncUser) keycloak.onAuthSuccess = undefined;
      if (keycloak.onAuthRefreshSuccess === syncUser) keycloak.onAuthRefreshSuccess = undefined;
      if (keycloak.onAuthLogout === clearUser) keycloak.onAuthLogout = undefined;
    };
  }, []);

  const contextValue = useMemo(
    () => ({
      user,
      isAuthenticated: !!user,
      isLoading,
      login,
      logout,
    }),
    [user, isLoading]
  );

  return (
    <AuthContext.Provider value={contextValue}>
      {children}
    </AuthContext.Provider>
  );
};

export const useAuth = () => useContext(AuthContext);
